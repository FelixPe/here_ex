defmodule HereEx.TokenProviderTest do
  use ExUnit.Case, async: true

  alias HereEx.{Positioning, TokenProvider}

  @endpoint "https://account.api.here.com/oauth2/token"
  @secret "test-secret+/="
  @properties """
  # credentials.properties
  here.user.id = test-user
  here.client.id = test-client
  here.access.key.id = test-key
  here.access.key.secret = #{@secret}
  here.token.endpoint.url = #{@endpoint}
  """

  @tag :tmp_dir
  test "loads a HERE export from disk and shares one signed token request across callers",
       context do
    path = Path.join(context.tmp_dir, "credentials.properties")
    File.write!(path, String.replace(@properties, "\n", "\r\n"))

    Req.Test.expect(__MODULE__, fn conn ->
      assert conn.method == "POST"
      assert conn.host == "account.api.here.com"
      assert conn.request_path == "/oauth2/token"

      assert Plug.Conn.get_req_header(conn, "content-type") == [
               "application/x-www-form-urlencoded"
             ]

      assert {:ok, "grant_type=client_credentials", conn} = Plug.Conn.read_body(conn)
      assert ["OAuth " <> header] = Plug.Conn.get_req_header(conn, "authorization")

      fields =
        for field <- String.split(header, ~r/,\s*/), into: %{} do
          [name, quoted] = String.split(field, "=", parts: 2)
          {name, quoted |> String.trim("\"") |> URI.decode()}
        end

      assert %{
               "oauth_consumer_key" => "test-key",
               "oauth_signature_method" => "HMAC-SHA256",
               "oauth_version" => "1.0",
               "oauth_nonce" => nonce,
               "oauth_timestamp" => timestamp,
               "oauth_signature" => signature
             } = fields

      assert nonce != ""
      assert abs(System.os_time(:second) - String.to_integer(timestamp)) < 30

      parameters =
        "grant_type=client_credentials&oauth_consumer_key=test-key&oauth_nonce=#{nonce}" <>
          "&oauth_signature_method=HMAC-SHA256&oauth_timestamp=#{timestamp}&oauth_version=1.0"

      base = "POST&" <> URI.encode_www_form(@endpoint) <> "&" <> URI.encode_www_form(parameters)

      assert signature ==
               Base.encode64(:crypto.mac(:hmac, :sha256, "test-secret%2B%2F%3D&", base))

      token_response(conn, "shared-token", 86_400)
    end)

    provider = start_provider(credentials_file: path)
    tasks = for _ <- 1..5, do: Task.async(fn -> TokenProvider.token(provider) end)
    assert Task.await_many(tasks) == List.duplicate({:ok, "shared-token"}, 5)
    Req.Test.verify!()
  end

  test "renews a short-lived token and uses the new bearer token for positioning" do
    Req.Test.expect(__MODULE__, fn conn -> token_response(conn, "old-token", 1) end)
    provider = start_provider(credentials_properties: @properties)
    assert TokenProvider.token(provider) == {:ok, "old-token"}

    Process.sleep(1_000)

    Req.Test.expect(__MODULE__, fn conn -> token_response(conn, "new-token", 60) end)

    Req.Test.expect(__MODULE__, fn conn ->
      assert conn.host == "positioning.hereapi.com"
      assert Plug.Conn.get_req_header(conn, "authorization") == ["Bearer new-token"]
      Req.Test.json(conn, %{"location" => %{"lat" => 1, "lng" => 2}})
    end)

    client = HereEx.new(token_provider: provider, req_options: req_options())
    assert {:ok, %{"location" => %{"lat" => 1, "lng" => 2}}} = Positioning.locate(client, %{})
    Req.Test.verify!()
  end

  test "rejects a token endpoint other than HERE without exposing credentials" do
    properties = String.replace(@properties, @endpoint, "https://example.com/oauth2/token")

    assert {:error, :invalid_token_endpoint} =
             TokenProvider.start_link(credentials_properties: properties)
  end

  test "does not follow token redirects or expose token endpoint response bodies" do
    Req.Test.expect(__MODULE__, fn conn ->
      conn
      |> Plug.Conn.put_resp_header("location", "https://example.com/token")
      |> Plug.Conn.send_resp(307, @secret)
    end)

    provider = start_provider(credentials_properties: @properties)
    client = HereEx.new(token_provider: provider, req_options: req_options())
    assert {:error, {:oauth, {:http_status, 307}}} = Positioning.locate(client, %{})
    Req.Test.verify!()
  end

  test "handles a malformed token response without sending a positioning request" do
    Req.Test.expect(__MODULE__, fn conn ->
      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.send_resp(200, ~s({"access_token":"fake-token",))
    end)

    provider = start_provider(credentials_properties: @properties)
    client = HereEx.new(token_provider: provider, req_options: req_options())
    assert {:error, {:oauth, :invalid_token_response}} = Positioning.locate(client, %{})
    Req.Test.verify!()
  end

  test "replays a rejected positioning request once with a fresh token" do
    measurements = %{"lte" => [%{"mcc" => 262, "mnc" => 1, "eci" => 123_456}]}
    Req.Test.expect(__MODULE__, fn conn -> token_response(conn, "rejected-token", 60) end)

    Req.Test.expect(__MODULE__, fn conn ->
      assert Plug.Conn.get_req_header(conn, "authorization") == ["Bearer rejected-token"]
      Plug.Conn.send_resp(conn, 401, "rejected")
    end)

    Req.Test.expect(__MODULE__, fn conn ->
      assert conn.host == "account.api.here.com"
      token_response(conn, "replacement-token", 60)
    end)

    Req.Test.expect(__MODULE__, fn conn ->
      assert conn.host == "positioning.hereapi.com"
      assert Plug.Conn.get_req_header(conn, "authorization") == ["Bearer replacement-token"]
      assert Plug.Conn.get_req_header(conn, "x-request-id") == ["trace-1"]
      assert {:ok, body, conn} = Plug.Conn.read_body(conn)
      assert JSON.decode!(body) == measurements
      Req.Test.json(conn, %{"location" => %{}})
    end)

    provider = start_provider(credentials_properties: @properties)
    client = HereEx.new(token_provider: provider, req_options: req_options())

    assert {:ok, %{"location" => %{}}} =
             Positioning.locate(client, measurements, request_id: "trace-1")

    Req.Test.verify!()
  end

  test "a late rejection does not invalidate a replacement token" do
    Req.Test.expect(__MODULE__, fn conn -> token_response(conn, "old-token", 60) end)
    Req.Test.expect(__MODULE__, fn conn -> token_response(conn, "new-token", 60) end)

    provider = start_provider(credentials_properties: @properties)
    assert {:ok, old_token} = TokenProvider.token(provider)
    assert :ok = TokenProvider.invalidate(provider, old_token)
    assert {:ok, "new-token"} = TokenProvider.token(provider)

    assert :ok = TokenProvider.invalidate(provider, old_token)
    assert {:ok, "new-token"} = TokenProvider.token(provider)
    Req.Test.verify!()
  end

  test "returns a second 401 without replaying again" do
    Req.Test.expect(__MODULE__, fn conn -> token_response(conn, "rejected-token", 60) end)

    Req.Test.expect(__MODULE__, fn conn ->
      assert conn.host == "discover.search.hereapi.com"
      assert Plug.Conn.get_req_header(conn, "authorization") == ["Bearer rejected-token"]
      Plug.Conn.send_resp(conn, 401, "")
    end)

    Req.Test.expect(__MODULE__, fn conn -> token_response(conn, "also-rejected", 60) end)

    Req.Test.expect(__MODULE__, fn conn ->
      assert Plug.Conn.get_req_header(conn, "authorization") == ["Bearer also-rejected"]
      Plug.Conn.send_resp(conn, 401, "no access")
    end)

    provider = start_provider(credentials_properties: @properties)
    client = HereEx.new(token_provider: provider, req_options: req_options())

    assert {:error, %Req.Response{status: 401, body: "no access"}} =
             HereEx.GeocodingSearch.discover(client, q: "Berlin", at: "52.52,13.4")

    Req.Test.verify!()
  end

  test "rejects combining managed auth with another authentication mode" do
    assert_raise ArgumentError, fn -> HereEx.new(token_provider: self(), api_key: "test-key") end
  end

  defp start_provider(opts) do
    provider = start_supervised!({TokenProvider, [req_options: req_options()] ++ opts})
    Req.Test.allow(__MODULE__, self(), provider)
    provider
  end

  defp req_options, do: [plug: {Req.Test, __MODULE__}]

  defp token_response(conn, token, lifetime) do
    Req.Test.json(conn, %{"access_token" => token, "expires_in" => lifetime})
  end
end
