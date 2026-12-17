defmodule HereEx.TokenProvider do
  @moduledoc """
  A supervised, in-memory cache for HERE OAuth access tokens.

  Start one provider per set of credentials and pass its registered name or PID
  to `HereEx.new/1`. It obtains a token on demand, reuses it across callers, and
  obtains a new one shortly before the lifetime reported by HERE elapses.
  """

  use GenServer

  @endpoint "https://account.api.here.com/oauth2/token"
  @grant_type {"grant_type", "client_credentials"}
  @credential_keys ~w(here.access.key.id here.access.key.secret here.token.endpoint.url)

  @type reason ::
          :unavailable
          | :request_failed
          | :invalid_token_response
          | {:http_status, non_neg_integer()}

  @doc false
  def child_spec(opts) do
    %{
      id: Keyword.get(opts, :name, __MODULE__),
      # Supervisors can log the start arguments; a closure keeps secrets out of the report.
      start: {__MODULE__, :start_link, [fn -> opts end]}
    }
  end

  @doc """
  Starts a provider using exactly one of `:credentials_file` (a path) or
  `:credentials_properties` (the contents of a HERE credential export).

  Accepts `:name` for registration and optional `:req_options` for the
  `:finch`, `:pool_timeout`, and `:receive_timeout` transport options.
  """
  @spec start_link(keyword() | (-> keyword())) :: GenServer.on_start()
  def start_link(opts) when is_function(opts, 0), do: start_link(opts.())

  def start_link(opts) when is_list(opts) do
    with {:ok, contents} <- read_credentials(opts),
         {:ok, key, secret} <- parse_credentials(contents) do
      req_opts = Keyword.get(opts, :req_options, [])
      GenServer.start_link(__MODULE__, {key, secret, req_opts}, Keyword.take(opts, [:name]))
    end
  end

  @doc """
  Gets a cached or newly issued access token from the provider.

  Errors do not include token endpoint response bodies or credentials.
  """
  @spec token(GenServer.server()) :: {:ok, String.t()} | {:error, reason()}
  def token(server), do: call(server, :token)

  @doc false
  @spec invalidate(GenServer.server(), String.t()) :: :ok | {:error, :unavailable}
  def invalidate(server, token) do
    # GenServer exits can include the call message; don't put a bearer token in it.
    call(server, {:invalidate, :crypto.hash(:sha256, token)})
  end

  defp call(server, message) do
    GenServer.call(server, message, :infinity)
  catch
    :exit, {reason, {GenServer, :call, _}} when reason in [:noproc, :normal, :shutdown] ->
      {:error, :unavailable}
  end

  @impl true
  def init({key, secret, req_opts}) do
    request =
      req_opts
      |> Keyword.take([:finch, :pool_timeout, :receive_timeout, :plug])
      |> Keyword.merge(retry: false, redirect: false, http_errors: :return)
      |> Req.new()

    {:ok, %{key: key, secret: secret, request: request, cached: nil}}
  end

  @impl true
  def format_status(status), do: %{status | state: :redacted}

  @impl true
  def handle_call(:token, _from, state) do
    now = System.monotonic_time(:millisecond)

    case state.cached do
      {token, renew_at} when now < renew_at ->
        {:reply, {:ok, token}, state}

      _ ->
        case fetch_token(state) do
          {:ok, token, lifetime} ->
            ttl = lifetime * 1_000
            renew_at = now + ttl - min(30_000, div(ttl, 10))
            {:reply, {:ok, token}, %{state | cached: {token, renew_at}}}

          {:error, _reason} = error ->
            {:reply, error, %{state | cached: nil}}
        end
    end
  end

  def handle_call({:invalidate, digest}, _from, %{cached: {token, _renew_at}} = state) do
    if :crypto.hash(:sha256, token) == digest do
      {:reply, :ok, %{state | cached: nil}}
    else
      {:reply, :ok, state}
    end
  end

  def handle_call({:invalidate, _digest}, _from, state), do: {:reply, :ok, state}

  defp read_credentials(opts) do
    case {opts[:credentials_file], opts[:credentials_properties]} do
      {path, nil} when is_binary(path) and byte_size(path) > 0 ->
        case File.read(path) do
          {:ok, contents} -> {:ok, contents}
          {:error, reason} -> {:error, {:credentials_file, reason}}
        end

      {nil, contents} when is_binary(contents) ->
        {:ok, contents}

      _ ->
        {:error, :expected_one_credentials_source}
    end
  end

  defp parse_credentials(contents) do
    fields =
      for line <- String.split(String.trim_leading(contents, "\uFEFF"), "\n"),
          [name, value] <- [String.split(line, "=", parts: 2)],
          name = String.trim(name),
          name in @credential_keys,
          do: {name, String.trim(value)}

    case Enum.sort(fields) do
      [
        {"here.access.key.id", key},
        {"here.access.key.secret", secret},
        {"here.token.endpoint.url", @endpoint}
      ]
      when key != "" and secret != "" ->
        {:ok, key, secret}

      [{_, _}, {_, _}, {"here.token.endpoint.url", url}] when url != @endpoint ->
        {:error, :invalid_token_endpoint}

      _ ->
        {:error, :invalid_credentials_properties}
    end
  end

  defp fetch_token(state) do
    case Req.post(state.request,
           url: @endpoint,
           form: [@grant_type],
           auth: authorization(state.key, state.secret)
         ) do
      {:ok, %Req.Response{status: 200, body: body}} -> parse_token(body)
      {:ok, %Req.Response{status: status}} -> {:error, {:http_status, status}}
      {:error, %Req.TransportError{}} -> {:error, :request_failed}
      {:error, _error} -> {:error, :invalid_token_response}
    end
  end

  defp parse_token(%{"access_token" => token, "expires_in" => lifetime})
       when is_binary(token) and is_integer(lifetime) and lifetime > 0 do
    if Regex.match?(~r/\A[A-Za-z0-9._~+\/-]+=*\z/, token),
      do: {:ok, token, lifetime},
      else: {:error, :invalid_token_response}
  end

  defp parse_token(_body), do: {:error, :invalid_token_response}

  defp authorization(key, secret) do
    fields = [
      {"oauth_consumer_key", key},
      {"oauth_nonce", Base.url_encode64(:crypto.strong_rand_bytes(16), padding: false)},
      {"oauth_signature_method", "HMAC-SHA256"},
      {"oauth_timestamp", Integer.to_string(System.os_time(:second))},
      {"oauth_version", "1.0"}
    ]

    # OAuth 1.0 signs the form field as well as the header parameters.
    params =
      [@grant_type | fields]
      |> Enum.sort()
      |> Enum.map_join("&", fn {name, value} -> "#{encode(name)}=#{encode(value)}" end)

    base = "POST&#{encode(@endpoint)}&#{encode(params)}"
    signature = :crypto.mac(:hmac, :sha256, encode(secret) <> "&", base) |> Base.encode64()

    "OAuth " <>
      Enum.map_join(fields ++ [{"oauth_signature", signature}], ", ", fn {name, value} ->
        ~s(#{name}="#{encode(value)}")
      end)
  end

  defp encode(value), do: URI.encode(value, &URI.char_unreserved?/1)
end
