defmodule HereEx.GeocodingSearch do
  @moduledoc """
  A client for [HERE Geocoding & Search API v7](https://docs.here.com/geocoding-and-search/docs/introduction-to-here-geocoding-search-api-v7).

  Pass HERE's query parameter names and values as a map or a list of pairs
  (use pairs for repeated parameters such as `in`). Names can be atoms or
  strings and are sent without renaming. Configure authentication with
  `HereEx.new/1`, not in the query parameters. HERE validates the inputs.

  All functions accept `:request_id` in their final options argument to
  send an `X-Request-ID` header. They return `{:ok, body}` on HTTP 200,
  `{:error, %Req.Response{}}` on other HTTP statuses, or `{:error, reason}`
  on transport or token acquisition failure. A 401 with a managed token
  discards that token and replays the request once with a fresh token.
  """

  alias HereEx.Request

  @type param :: {atom() | String.t(), String.t() | number() | boolean()}
  @type params ::
          %{optional(atom() | String.t()) => String.t() | number() | boolean()} | [param()]

  @doc "Finds coordinates and address details from a free-form or structured address query."
  @spec geocode(HereEx.t(), params(), keyword()) :: Request.result()
  def geocode(client, params, opts \\ []), do: get(client, "geocode", params, opts)

  @doc "Finds the nearest address to a coordinate."
  @spec reverse_geocode(HereEx.t(), params(), keyword()) :: Request.result()
  def reverse_geocode(client, params, opts \\ []), do: get(client, "revgeocode", params, opts)

  @doc "Searches for places and addresses with a free-form query."
  @spec discover(HereEx.t(), params(), keyword()) :: Request.result()
  def discover(client, params, opts \\ []), do: get(client, "discover", params, opts)

  @doc "Searches for places by category, name, or other filters."
  @spec browse(HereEx.t(), params(), keyword()) :: Request.result()
  def browse(client, params, opts \\ []), do: get(client, "browse", params, opts)

  @doc "Completes a partial address query."
  @spec autocomplete(HereEx.t(), params(), keyword()) :: Request.result()
  def autocomplete(client, params, opts \\ []), do: get(client, "autocomplete", params, opts)

  @doc "Suggests addresses and places for a partial search query."
  @spec autosuggest(HereEx.t(), params(), keyword()) :: Request.result()
  def autosuggest(client, params, opts \\ []), do: get(client, "autosuggest", params, opts)

  @doc "Fetches a result by its HERE `id`."
  @spec lookup(HereEx.t(), params(), keyword()) :: Request.result()
  def lookup(client, params, opts \\ []), do: get(client, "lookup", params, opts)

  @doc "Runs Discover as a POST, sending `route` in the form body when supplied."
  @spec discover_post(HereEx.t(), params(), keyword()) :: Request.result()
  def discover_post(client, params, opts \\ []), do: post_search(client, "discover", params, opts)

  @doc "Runs Browse as a POST, sending `route` in the form body when supplied."
  @spec browse_post(HereEx.t(), params(), keyword()) :: Request.result()
  def browse_post(client, params, opts \\ []), do: post_search(client, "browse", params, opts)

  @doc "Runs Autosuggest as a POST, sending `route` in the form body when supplied."
  @spec autosuggest_post(HereEx.t(), params(), keyword()) :: Request.result()
  def autosuggest_post(client, params, opts \\ []),
    do: post_search(client, "autosuggest", params, opts)

  @doc "Fetches multiple results by HERE ID. The list of IDs is sent in the form body."
  @spec lookup_many(HereEx.t(), [String.t()], params(), keyword()) :: Request.result()
  def lookup_many(client, ids, params \\ [], opts \\ []) when is_list(ids) do
    run(client, :post, "lookup", params, opts, form: [ids: Enum.join(ids, ",")])
  end

  @doc """
  Reverse geocodes multiple coordinates in one request.

  Each sub-request is a map or list of pairs with a unique `id` and either
  `at` or `in`. Shared parameters such as `lang` go in `params`. The
  sub-requests are sent as newline-separated query strings in the body.
  """
  @spec multi_reverse_geocode(HereEx.t(), [params()], params(), keyword()) :: Request.result()
  def multi_reverse_geocode(client, subrequests, params \\ [], opts \\ [])
      when is_list(subrequests) do
    body = Enum.map_join(subrequests, "\n", &URI.encode_query/1)

    run(client, :post, "multi-revgeocode", params, opts,
      body: body,
      headers: [{"content-type", "text/plain; charset=UTF-8"}]
    )
  end

  defp get(client, endpoint, params, opts), do: run(client, :get, endpoint, params, opts, [])

  defp post_search(client, endpoint, params, opts) do
    {form, params} = Enum.split_with(params, fn {name, _} -> to_string(name) == "route" end)
    body_opts = if form == [], do: [], else: [form: form]
    run(client, :post, endpoint, params, opts, body_opts)
  end

  defp run(client, method, endpoint, params, opts, body_opts) do
    params =
      Enum.map(params, fn
        {name, _value} when name in [:apiKey, "apiKey"] ->
          raise ArgumentError, "configure apiKey with HereEx.new/1"

        pair ->
          pair
      end)

    Request.run(
      client,
      [
        method: method,
        url: "https://#{endpoint}.search.hereapi.com/v1/#{endpoint}",
        params: params,
        request_id: opts[:request_id]
      ] ++ body_opts
    )
  end
end
