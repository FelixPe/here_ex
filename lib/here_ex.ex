defmodule HereEx do
  @moduledoc """
  An authenticated client for HERE APIs.

  Use `new/1` to create a client, then pass it to `HereEx.Positioning` or
  `HereEx.GeocodingSearch`. Requests use Req's default Finch transport.
  """

  @derive {Inspect, only: []}
  @enforce_keys [:request, :auth_params]
  defstruct [:request, :auth_params, :token_provider]

  @opaque t :: %__MODULE__{
            request: Req.Request.t(),
            auth_params: [{String.t(), String.t()}],
            token_provider: GenServer.server() | nil
          }

  @typedoc "Result of an API call."
  @type result ::
          {:ok, term()}
          | {:error, Req.Response.t() | Exception.t() | {:oauth, HereEx.TokenProvider.reason()}}

  @doc """
  Creates a client with exactly one of `:api_key`, `:bearer_token`, or
  `:token_provider` (a `HereEx.TokenProvider` process name or PID).

  Tokens passed via `:bearer_token` are not renewed. To obtain and renew
  tokens from a HERE credentials export, use `:token_provider` instead.
  Optional `:req_options` are passed to Req for API requests.

  Retries and redirects are disabled by default.
  """
  @spec new(keyword()) :: t()
  def new(opts) do
    provider = opts[:token_provider]

    {auth, auth_params} =
      case {opts[:api_key], opts[:bearer_token], provider} do
        {key, nil, nil} when is_binary(key) and byte_size(key) > 0 ->
          {nil, [{"apiKey", key}]}

        {nil, token, nil} when is_binary(token) and byte_size(token) > 0 ->
          {{:bearer, token}, []}

        {nil, nil, name} when is_atom(name) and not is_nil(name) ->
          {nil, []}

        {nil, nil, pid} when is_pid(pid) ->
          {nil, []}

        {_, _, nil} ->
          raise ArgumentError, "provide exactly one non-empty :api_key or :bearer_token"

        _ ->
          raise ArgumentError,
                "provide exactly one authentication option: :api_key, :bearer_token, or :token_provider"
      end

    request =
      [retry: false, redirect: false]
      |> Keyword.merge(Keyword.get(opts, :req_options, []))
      |> Keyword.put(:auth, auth)
      |> Req.new()

    %__MODULE__{request: request, auth_params: auth_params, token_provider: provider}
  end
end
