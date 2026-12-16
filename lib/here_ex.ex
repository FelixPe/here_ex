defmodule HereEx do
  @moduledoc """
  An authenticated client for HERE APIs.

  Use `new/1` to create a client, then pass it to `HereEx.Positioning.locate/3`.
  Requests use Req's default Finch transport.
  """

  @derive {Inspect, only: []}
  @enforce_keys [:request, :auth_params]
  defstruct [:request, :auth_params]

  @opaque t :: %__MODULE__{request: Req.Request.t(), auth_params: [{String.t(), String.t()}]}

  @doc """
  Creates a client with exactly one non-empty `:api_key` or `:bearer_token`.

  Bearer tokens are supplied by the caller; this library does not obtain or
  refresh them. Optional `:req_options` are passed to Req, for example to
  configure timeouts or use a custom Finch pool.

  Retries and redirects are disabled by default.
  """
  @spec new(keyword()) :: t()
  def new(opts) do
    {auth, auth_params} =
      case {opts[:api_key], opts[:bearer_token]} do
        {key, nil} when is_binary(key) and byte_size(key) > 0 ->
          {nil, [{"apiKey", key}]}

        {nil, token} when is_binary(token) and byte_size(token) > 0 ->
          {{:bearer, token}, []}

        _ ->
          raise ArgumentError, "provide exactly one non-empty :api_key or :bearer_token"
      end

    request =
      [retry: false, redirect: false]
      |> Keyword.merge(Keyword.get(opts, :req_options, []))
      |> Keyword.put(:auth, auth)
      |> Req.new()

    %__MODULE__{request: request, auth_params: auth_params}
  end
end
