# HereEx

An Elixir client for
[HERE Network Positioning v2](https://docs.here.com/positioning/reference/here-network-positioning-api-v2-postlocate)
and [HERE Geocoding & Search API v7](https://docs.here.com/geocoding-and-search/docs/introduction-to-here-geocoding-search-api-v7).
Requests use Req with Finch as the default transport.

## Installation

Once published on Hex, add `here_ex` to your dependencies. HereEx requires Elixir 1.18 or later.

```elixir
{:here_ex, "~> 0.3.0"}
```

## Estimate a location

```elixir
client = HereEx.new(api_key: System.fetch_env!("HERE_API_KEY"))

measurements = %{
  "lte" => [%{"mcc" => 262, "mnc" => 1, "eci" => 123_456}]
}

case HereEx.Positioning.locate(client, measurements, confidence: 90, fallback: ["area"]) do
  {:ok, %{"location" => location}} -> {:ok, location}
  {:error, %Req.Response{status: status, body: body}} -> {:error, {status, body}}
  {:error, exception} -> {:error, exception}
end
```

Replace the example measurements with your device's cellular and/or Wi-Fi
observations. Use the field names in the HERE reference; HERE validates the
payload. See `HereEx.Positioning.locate/3` for optional query parameters and
the request ID header.

## Geocode addresses and search for places

```elixir
client = HereEx.new(api_key: System.fetch_env!("HERE_API_KEY"))

HereEx.GeocodingSearch.geocode(client, q: "Unter den Linden, Berlin")
HereEx.GeocodingSearch.reverse_geocode(client, at: "52.521,13.3807")
HereEx.GeocodingSearch.discover(client, q: "coffee", at: "52.521,13.3807", limit: 5)
```

`HereEx.GeocodingSearch` also supports `browse/2`, `autocomplete/2`,
`autosuggest/2`, and `lookup/2`. Use HERE's query parameter names; a list
of pairs lets you repeat a key such as `in`. Responses contain the full
decoded body, not just the result items.

For long routes, use `discover_post/2`, `browse_post/2`, or `autosuggest_post/2`
with `route` in the parameters; it goes in the form body. Use `lookup_many/3`
to look up a list of HERE IDs, or `multi_reverse_geocode/3` to reverse
geocode multiple coordinates synchronously:

```elixir
HereEx.GeocodingSearch.multi_reverse_geocode(
  client,
  [[id: "a", at: "52.521,13.3807"], [id: "b", at: "48.14,11.58"]],
  limit: 1
)
```

The separate Batch API and restricted Signals endpoint are not supported.
HTTP errors preserve the response status, headers, and body. The client
does not retry requests or follow redirects by default.

## OAuth with `credentials.properties`

Add a token provider to your application's supervision tree. For a mounted
credential file, set `HERE_CREDENTIALS_FILE` to its path:

```elixir
children = [
  {HereEx.TokenProvider,
   name: MyApp.HereTokens, credentials_file: System.fetch_env!("HERE_CREDENTIALS_FILE")}
]

# After your supervisor starts the provider:
client = HereEx.new(token_provider: MyApp.HereTokens)
```

If your deployment injects the file contents as a secret, replace the
`credentials_file` option with
`credentials_properties: System.fetch_env!("HERE_CREDENTIALS_PROPERTIES")`.
Pass the raw multiline export. You can also read either option from your
application's runtime config, using `config/runtime.exs` to load it from a
secret source rather than hardcoding it.

The provider reads the export when it starts and caches access tokens only
in memory. It requests a new token on demand shortly before the current one
expires, based on HERE's `expires_in` response. Keep the file readable only
by the application user, never commit it, and restart the provider after
rotating file credentials. If the contents come from injected runtime
configuration, restart the application with the updated secret.

If token acquisition fails, API calls return `{:error, {:oauth, reason}}`
without sending the request. If HERE returns HTTP 401 to a request that
used a managed token, HereEx discards the rejected token (if it is still
cached), fetches a fresh one, and replays the same request once. A second
401 is returned as `{:error, %Req.Response{status: 401}}`. Requests
authenticated with an API key or a static bearer token are never replayed.

For tokens you manage yourself, use
`HereEx.new(bearer_token: System.fetch_env!("HERE_ACCESS_TOKEN"))`. Supply
exactly one of `:api_key`, `:bearer_token`, and `:token_provider`.

## Development and releases

Run `mix deps.get` and `mix precommit` for the local quality checks. Tests
stub the HTTP transport and do not require HERE credentials.

For the first release, a maintainer runs `mix hex.publish` from this branch
to create the package and publish the docs. To preview the tarball locally
without publishing, run `mix hex.build`.

After the first publish, add a [Hex workload identity](https://hex.pm/docs/workload-identity)
under package Settings > Workload identities. Set the repository to
`FelixPe/here_ex`, the workflow to `release.yml`, and the GitHub environment
to `hex`. For later releases, bump the version in `mix.exs`, run the checks,
and push the matching `v<version>` tag. The workflow checks the tag and
publishes with GitHub OIDC. If staged publishing is enabled, approve the
release on hex.pm.
Do not push a release tag for a version already published manually.

## License

MIT. See `LICENSE`.
