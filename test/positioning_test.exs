defmodule HereEx.PositioningTest do
  use ExUnit.Case, async: true

  alias HereEx.Positioning

  @measurements %{"lte" => [%{"mcc" => 262, "mnc" => 1, "eci" => 123_456}]}
  @position %{"location" => %{"lat" => 48.14, "lng" => 11.58, "accuracy" => 200}}

  test "posts HERE measurements with API key and positioning options" do
    Req.Test.expect(__MODULE__, fn conn ->
      assert conn.method == "POST"
      assert conn.host == "positioning.hereapi.com"
      assert conn.request_path == "/v2/locate"
      assert Plug.Conn.get_req_header(conn, "content-type") == ["application/json"]
      assert Plug.Conn.get_req_header(conn, "x-request-id") == ["trace-1"]
      assert Plug.Conn.get_req_header(conn, "authorization") == []

      assert URI.decode_query(conn.query_string) == %{
               "apiKey" => "key+&",
               "billingTag" => "ABCD+EFGH",
               "confidence" => "90",
               "fallback" => "area,singleWifi",
               "desired" => "altitude",
               "required" => "altitude"
             }

      assert {:ok, body, conn} = Plug.Conn.read_body(conn)
      assert JSON.decode!(body) == @measurements
      Req.Test.json(conn, @position)
    end)

    client = HereEx.new(api_key: "key+&", req_options: [plug: {Req.Test, __MODULE__}])

    assert {:ok, @position} =
             Positioning.locate(client, @measurements,
               billing_tag: "ABCD+EFGH",
               confidence: 90,
               fallback: ["area", "singleWifi"],
               desired: ["altitude"],
               required: ["altitude"],
               request_id: "trace-1"
             )

    Req.Test.verify!()
  end

  test "sends a bearer token without an API key" do
    Req.Test.expect(__MODULE__, fn conn ->
      assert Plug.Conn.get_req_header(conn, "authorization") == ["Bearer sample-token"]
      assert conn.query_string == ""
      Req.Test.json(conn, @position)
    end)

    client =
      HereEx.new(bearer_token: "sample-token", req_options: [plug: {Req.Test, __MODULE__}])

    assert {:ok, @position} = Positioning.locate(client, @measurements)
    Req.Test.verify!()
  end

  test "rejects missing, empty, or ambiguous credentials without echoing them" do
    for opts <- [[], [api_key: ""], [api_key: "secret", bearer_token: "secret"]] do
      assert_raise ArgumentError, "provide exactly one non-empty :api_key or :bearer_token", fn ->
        HereEx.new(opts)
      end
    end
  end

  test "keeps credentials out of the client's inspect output" do
    for mode <- [:api_key, :bearer_token] do
      refute inspect(HereEx.new([{mode, "sample-secret"}])) =~ "sample-secret"
    end
  end

  test "returns HERE's HTTP failure with the response headers and body" do
    error = %{"title" => "Position not found", "code" => "E606404"}

    Req.Test.expect(__MODULE__, fn conn ->
      conn
      |> Plug.Conn.put_resp_header("x-correlation-id", "trace-2")
      |> Plug.Conn.put_status(404)
      |> Req.Test.json(error)
    end)

    assert {:error, %Req.Response{status: 404, body: ^error} = response} =
             Positioning.locate(client(), @measurements)

    assert Req.Response.get_header(response, "x-correlation-id") == ["trace-2"]
    Req.Test.verify!()
  end

  test "returns transport failures without retrying the POST" do
    Req.Test.expect(__MODULE__, fn conn ->
      Req.Test.transport_error(conn, :timeout)
    end)

    assert {:error, %Req.TransportError{reason: :timeout}} =
             Positioning.locate(client(), @measurements)

    Req.Test.verify!()
  end

  test "does not follow redirects with credentials" do
    Req.Test.expect(__MODULE__, fn conn ->
      conn
      |> Plug.Conn.put_resp_header("location", "https://example.com/v2/locate")
      |> Plug.Conn.send_resp(307, "")
    end)

    assert {:error, %Req.Response{status: 307}} = Positioning.locate(client(), @measurements)
    Req.Test.verify!()
  end

  test "does not replay a 401 for a static bearer token" do
    Req.Test.expect(__MODULE__, fn conn -> Plug.Conn.send_resp(conn, 401, "") end)

    client =
      HereEx.new(bearer_token: "sample-token", req_options: [plug: {Req.Test, __MODULE__}])

    assert {:error, %Req.Response{status: 401}} = Positioning.locate(client, @measurements)
    Req.Test.verify!()
  end

  defp client do
    HereEx.new(api_key: "test-key", req_options: [plug: {Req.Test, __MODULE__}])
  end
end
