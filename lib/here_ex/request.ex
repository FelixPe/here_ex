defmodule HereEx.Request do
  @moduledoc false

  alias HereEx.TokenProvider

  @type result ::
          {:ok, term()}
          | {:error, Req.Response.t() | Exception.t() | {:oauth, TokenProvider.reason()}}

  @spec run(HereEx.t(), keyword()) :: result()
  def run(%HereEx{} = client, opts) do
    {params, opts} = Keyword.pop(opts, :params, [])
    {request_id, opts} = Keyword.pop(opts, :request_id)
    request = put_params(client.request, client.auth_params ++ params, opts[:form] || [])

    opts =
      if is_nil(request_id) do
        opts
      else
        Keyword.update(opts, :headers, [{"x-request-id", request_id}], fn headers ->
          [{"x-request-id", request_id} | headers]
        end)
      end

    attempt(client, request, Keyword.put(opts, :http_errors, :return), true)
  end

  # HERE rejects a 401 before processing it, so a single replay with a fresh token is safe.
  defp attempt(client, request, opts, replay?) do
    with {:ok, request, token} <- authenticate(client, request) do
      case Req.request(request, opts) do
        {:ok, %Req.Response{status: 200, body: body}} ->
          {:ok, body}

        {:ok, %Req.Response{status: 401} = response} when not is_nil(token) ->
          TokenProvider.invalidate(client.token_provider, token)
          if replay?, do: attempt(client, request, opts, false), else: {:error, response}

        {:ok, response} ->
          {:error, response}

        {:error, _exception} = error ->
          error
      end
    end
  end

  defp authenticate(%HereEx{token_provider: nil}, request), do: {:ok, request, nil}

  defp authenticate(%HereEx{token_provider: provider}, request) do
    case TokenProvider.token(provider) do
      {:ok, token} -> {:ok, Req.merge(request, auth: {:bearer, token}), token}
      {:error, reason} -> {:error, {:oauth, reason}}
    end
  end

  defp put_params(request, params, form) do
    # Req's option merge expects keyword lists; HERE also uses string keys and repeated keys.
    names = MapSet.new(params ++ form, fn {name, _} -> to_string(name) end)
    defaults = Req.Request.get_option(request, :params, [])
    defaults = Enum.reject(defaults, fn {name, _} -> MapSet.member?(names, to_string(name)) end)
    Req.Request.merge_options(request, params: defaults ++ params)
  end
end
