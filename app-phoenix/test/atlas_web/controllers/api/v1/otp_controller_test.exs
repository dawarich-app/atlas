defmodule AtlasWeb.Api.V1.OtpControllerTest do
  use AtlasWeb.ConnCase, async: false

  setup do
    bypass = Bypass.open()
    previous = System.get_env("OTP_URL")
    System.put_env("OTP_URL", "http://localhost:#{bypass.port}")

    on_exit(fn ->
      if previous, do: System.put_env("OTP_URL", previous), else: System.delete_env("OTP_URL")
    end)

    Atlas.Settings.set("transit_backend", "otp")
    {:ok, bypass: bypass}
  end

  @query %{
    "query" =>
      "query($id: String!) { stop(id: $id) { name stoptimesWithoutPatterns { headsign } } }",
    "variables" => %{"id" => "1:900003201"}
  }

  test "a GraphQL request reaches OTP intact and OTP's answer comes back byte for byte",
       %{conn: conn, bypass: bypass} do
    # GraphQL errors arrive as 200 with "errors"; they must pass through as they are.
    body = ~s({"errors": [{"message":"Validation error"}],"data":{"stop":null}})

    Bypass.expect_once(bypass, "POST", "/otp/gtfs/v1", fn c ->
      {:ok, raw, c} = Plug.Conn.read_body(c)
      assert Jason.decode!(raw) == @query
      assert ["application/json" <> _] = Plug.Conn.get_req_header(c, "content-type")
      c |> Plug.Conn.put_resp_content_type("application/json") |> Plug.Conn.resp(200, body)
    end)

    conn =
      conn
      |> put_req_header("content-type", "application/json")
      |> post("/api/v1/otp/otp/gtfs/v1", Jason.encode!(@query))

    assert conn.status == 200
    assert conn.resp_body == body
  end

  test "a raw application/graphql body is forwarded as sent", %{conn: conn, bypass: bypass} do
    Bypass.expect_once(bypass, "POST", "/otp/gtfs/v1", fn c ->
      {:ok, raw, c} = Plug.Conn.read_body(c)
      assert raw == "{ feeds { feedId } }"
      assert ["application/graphql"] = Plug.Conn.get_req_header(c, "content-type")
      Plug.Conn.resp(c, 200, ~s({"data":{"feeds":[]}}))
    end)

    conn =
      conn
      |> put_req_header("content-type", "application/graphql")
      |> post("/api/v1/otp/otp/gtfs/v1", "{ feeds { feedId } }")

    assert conn.resp_body == ~s({"data":{"feeds":[]}})
  end

  test "a MOTIS deployment answers 501 instead of reaching OTP", %{conn: conn, bypass: bypass} do
    Atlas.Settings.set("transit_backend", "motis")
    Bypass.stub(bypass, "POST", "/otp/gtfs/v1", fn _c -> flunk("OTP is not the backend") end)

    resp =
      conn
      |> put_req_header("content-type", "application/json")
      |> post("/api/v1/otp/otp/gtfs/v1", Jason.encode!(@query))
      |> json_response(501)

    assert resp["error"]["code"] == "TRANSPORT_UNSUPPORTED"
    Bypass.pass(bypass)
  end

  test "an unreachable OTP is a 503", %{conn: conn, bypass: bypass} do
    Bypass.down(bypass)

    resp =
      conn
      |> put_req_header("content-type", "application/json")
      |> post("/api/v1/otp/otp/gtfs/v1", Jason.encode!(@query))
      |> json_response(503)

    assert resp["error"]["code"] == "UPSTREAM_UNAVAILABLE"
    refute resp["error"]["message"] =~ "localhost"
  end
end
