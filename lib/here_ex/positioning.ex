defmodule HereEx.Positioning do
  @moduledoc """
  [HERE Network Positioning v2](https://docs.here.com/positioning/reference/here-network-positioning-api-v2-postlocate).
  """

  @url "https://positioning.hereapi.com/v2/locate"
  @query_options [
    billing_tag: "billingTag",
    confidence: "confidence",
    fallback: "fallback",
    desired: "desired",
    required: "required"
  ]

  @doc """
  Estimates a location from cellular and/or Wi-Fi measurements.

  Pass a map using HERE's JSON field names. The service validates the measurement
  fields and ranges; the client sends the map without renaming its keys.

  ## Options

    * `:billing_tag` - billing tags separated by `+`.
    * `:confidence` - an integer between 50 and 99 (HERE defaults to 68).
    * `:fallback` - a list or comma-separated string of `"area"`, `"any"`, and
      `"singleWifi"` as permitted by the caller.
    * `:desired` - `"altitude"` (or a list containing it); include it when available.
    * `:required` - `"altitude"` (or a list containing it); fail if unavailable.
    * `:request_id` - a string sent as the `X-Request-ID` header.

  Returns `{:ok, body}` on HTTP 200, `{:error, %Req.Response{}}` on other
  HTTP statuses, or `{:error, exception}` on request failures. When using
  `HereEx.TokenProvider`, token failures return `{:error, {:oauth, reason}}`
  without sending the positioning request. A positioning HTTP 401 clears
  the rejected cached token for the next call without replaying the POST.
  """
  @spec locate(HereEx.t(), map(), keyword()) ::
          {:ok, term()}
          | {:error, Req.Response.t() | Exception.t() | {:oauth, HereEx.TokenProvider.reason()}}
  def locate(%HereEx{} = client, measurements, opts \\ [])
      when is_map(measurements) do
    with {:ok, request, token} <- authenticated_request(client) do
      case post_location(request, client.auth_params, measurements, opts) do
        {:error, %Req.Response{status: 401}} = error when not is_nil(token) ->
          HereEx.TokenProvider.invalidate(client.token_provider, token)
          error

        result ->
          result
      end
    end
  end

  defp authenticated_request(%HereEx{request: request, token_provider: nil}),
    do: {:ok, request, nil}

  defp authenticated_request(%HereEx{request: request, token_provider: provider}) do
    case HereEx.TokenProvider.token(provider) do
      {:ok, token} -> {:ok, Req.merge(request, auth: {:bearer, token}), token}
      {:error, reason} -> {:error, {:oauth, reason}}
    end
  end

  defp post_location(request, auth_params, measurements, opts) do
    params =
      for {option, field} <- @query_options,
          value = opts[option],
          not is_nil(value),
          do: {field, encode_param(value)}

    headers =
      case opts[:request_id] do
        nil -> []
        id -> [{"x-request-id", id}]
      end

    case Req.post(request,
           url: @url,
           json: measurements,
           params: auth_params ++ params,
           headers: headers,
           http_errors: :return
         ) do
      {:ok, %Req.Response{status: 200, body: body}} -> {:ok, body}
      {:ok, response} -> {:error, response}
      {:error, _exception} = error -> error
    end
  end

  defp encode_param(value) when is_list(value), do: Enum.join(value, ",")
  defp encode_param(value), do: value
end
