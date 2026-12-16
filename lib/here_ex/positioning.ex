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
  HTTP statuses, or `{:error, exception}` on request failures.
  """
  @spec locate(HereEx.t(), map(), keyword()) ::
          {:ok, term()} | {:error, Req.Response.t() | Exception.t()}
  def locate(%HereEx{request: request, auth_params: auth_params}, measurements, opts \\ [])
      when is_map(measurements) do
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
