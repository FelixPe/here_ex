defmodule HereEx.GeocodingSearchTest do
  use ExUnit.Case, async: true

  alias HereEx.GeocodingSearch, as: Search

  @results %{"items" => [%{"title" => "Berlin", "position" => %{"lat" => 52.52, "lng" => 13.4}}]}

  test "routes GET requests to the seven HERE search endpoints" do
    for {function, endpoint, params} <- [
          {:geocode, "geocode", %{"qq" => "city=Berlin;country=Germany"}},
          {:reverse_geocode, "revgeocode", [at: "52.52,13.4"]},
          {:discover, "discover", [q: "Berlin", at: "52.52,13.4"]},
          {:browse, "browse", [at: "52.52,13.4"]},
          {:autocomplete, "autocomplete", [q: "Berl"]},
          {:autosuggest, "autosuggest", [q: "Berl", at: "52.52,13.4"]},
          {:lookup, "lookup", [id: "here:example"]}
        ] do
      Req.Test.expect(__MODULE__, fn conn ->
        assert conn.method == "GET"
        assert conn.host == "#{endpoint}.search.hereapi.com"
        assert conn.request_path == "/v1/#{endpoint}"
        assert Plug.Conn.get_req_header(conn, "authorization") == []

        assert URI.decode_query(conn.query_string) ==
                 Map.new(params, fn {key, value} -> {to_string(key), value} end)
                 |> Map.put("apiKey", "key+&")

        Req.Test.json(conn, @results)
      end)

      assert {:ok, @results} = apply(Search, function, [client(), params])
    end

    Req.Test.verify!()
  end

  test "encodes HERE wire keys and repeated parameters without overriding client credentials" do
    Req.Test.expect(__MODULE__, fn conn ->
      assert Plug.Conn.get_req_header(conn, "authorization") == ["Bearer sample-token"]
      assert Plug.Conn.get_req_header(conn, "x-request-id") == ["search-1"]

      assert conn.query_string |> URI.query_decoder() |> Enum.sort() ==
               [
                 {"evStation[connectorType]", "iec62196Type2CCS"},
                 {"in", "bbox:13.0,52.0,14.0,53.0"},
                 {"in", "countryCode:DEU"},
                 {"lang", "de-DE"},
                 {"limit", "3"},
                 {"q", "Café + Bäckerei & mehr"}
               ]

      Req.Test.json(conn, @results)
    end)

    client = client([bearer_token: "sample-token"], params: [lang: "de-DE", limit: 1])

    assert {:ok, @results} =
             Search.discover(
               client,
               [
                 q: "Café + Bäckerei & mehr",
                 in: "bbox:13.0,52.0,14.0,53.0",
                 in: "countryCode:DEU",
                 limit: 3
               ] ++ [{"evStation[connectorType]", "iec62196Type2CCS"}],
               request_id: "search-1"
             )

    Req.Test.verify!()
  end

  test "requires API keys to be supplied through the client" do
    assert_raise ArgumentError, "configure apiKey with HereEx.new/1", fn ->
      Search.discover(client(), %{"apiKey" => "other-key", "q" => "Berlin"})
    end
  end

  test "sends long routes in form bodies for Discover, Browse, and Autosuggest POST" do
    route = "BFoz5xJ67i1B1B7PzIhaxL7Y;w=5000"

    for {function, endpoint, params} <- [
          {:discover_post, "discover", [q: "coffee", at: "52.52,13.4"]},
          {:browse_post, "browse", [at: "52.52,13.4"]},
          {:autosuggest_post, "autosuggest", [q: "cof", at: "52.52,13.4"]}
        ] do
      Req.Test.expect(__MODULE__, fn conn ->
        assert conn.method == "POST"
        assert conn.host == "#{endpoint}.search.hereapi.com"
        assert conn.request_path == "/v1/#{endpoint}"
        assert URI.decode_query(conn.query_string)["at"] == "52.52,13.4"
        refute Map.has_key?(URI.decode_query(conn.query_string), "route")
        assert read_form(conn) == %{"route" => route}
        Req.Test.json(conn, @results)
      end)

      client = client([api_key: "key+&"], params: [route: "default-route"])
      assert {:ok, @results} = apply(Search, function, [client, [{:route, route} | params]])
    end

    Req.Test.verify!()
  end

  test "omits the optional POST body when there is no route" do
    Req.Test.expect(__MODULE__, fn conn ->
      assert conn.method == "POST"
      assert Plug.Conn.get_req_header(conn, "content-type") == []
      assert {:ok, "", conn} = Plug.Conn.read_body(conn)
      Req.Test.json(conn, @results)
    end)

    assert {:ok, @results} = Search.discover_post(client(), q: "Berlin", at: "52.52,13.4")
    Req.Test.verify!()
  end

  test "looks up multiple HERE IDs using a comma-separated form field" do
    Req.Test.expect(__MODULE__, fn conn ->
      assert conn.method == "POST"
      assert conn.host == "lookup.search.hereapi.com"
      assert conn.request_path == "/v1/lookup"
      assert URI.decode_query(conn.query_string) == %{"apiKey" => "key+&", "lang" => "de-DE"}
      assert read_form(conn) == %{"ids" => "here:one,here:two"}
      Req.Test.json(conn, @results)
    end)

    assert {:ok, @results} = Search.lookup_many(client(), ["here:one", "here:two"], lang: "de-DE")
    Req.Test.verify!()
  end

  test "sends one encoded request per line for multi-reverse geocoding" do
    Req.Test.expect(__MODULE__, fn conn ->
      assert conn.method == "POST"
      assert conn.host == "multi-revgeocode.search.hereapi.com"
      assert conn.request_path == "/v1/multi-revgeocode"
      assert URI.decode_query(conn.query_string) == %{"apiKey" => "key+&", "limit" => "2"}
      assert Plug.Conn.get_req_header(conn, "content-type") == ["text/plain; charset=UTF-8"]
      assert {:ok, body, conn} = Plug.Conn.read_body(conn)

      assert body |> String.split("\n") |> Enum.map(&URI.decode_query/1) == [
               %{"id" => "a", "at" => "52.4,13.4"},
               %{"id" => "b", "in" => "circle:52.3,13.4;r=100", "bearing" => "90"}
             ]

      Req.Test.json(conn, @results)
    end)

    requests = [
      [id: "a", at: "52.4,13.4"],
      %{"id" => "b", "in" => "circle:52.3,13.4;r=100", "bearing" => 90}
    ]

    assert {:ok, @results} = Search.multi_reverse_geocode(client(), requests, limit: 2)
    Req.Test.verify!()
  end

  test "returns the HERE error response without following redirects" do
    Req.Test.expect(__MODULE__, fn conn ->
      conn
      |> Plug.Conn.put_resp_header("location", "https://example.com/v1/geocode")
      |> Plug.Conn.send_resp(307, "redirect")
    end)

    assert {:error, %Req.Response{status: 307, body: "redirect"} = response} =
             Search.geocode(client(), q: "Berlin")

    assert Req.Response.get_header(response, "location") == ["https://example.com/v1/geocode"]
    Req.Test.verify!()
  end

  defp client(auth \\ [api_key: "key+&"], opts \\ []) do
    HereEx.new(auth ++ [req_options: [plug: {Req.Test, __MODULE__}] ++ opts])
  end

  defp read_form(conn) do
    assert Plug.Conn.get_req_header(conn, "content-type") == ["application/x-www-form-urlencoded"]
    assert {:ok, body, _conn} = Plug.Conn.read_body(conn)
    URI.decode_query(body)
  end
end
