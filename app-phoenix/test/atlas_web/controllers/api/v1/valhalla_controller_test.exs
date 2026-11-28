defmodule AtlasWeb.Api.V1.ValhallaControllerTest do
  use AtlasWeb.ConnCase, async: false

  setup do
    bypass = Bypass.open()
    System.put_env("VALHALLA_URL", "http://localhost:#{bypass.port}")
    on_exit(fn -> System.delete_env("VALHALLA_URL") end)
    {:ok, bypass: bypass}
  end

  @request ~s({"locations":[{"lat":52.5,"lon":13.4},{"lat":52.52,"lon":13.42,"type":"through"},{"lat":52.6,"lon":13.5}],"costing":"bicycle","costing_options":{"bicycle":{"use_hills":0.1,"bicycle_type":"road"}},"alternates":2,"language":"de-DE"})

  test "GET /api/v1/valhalla/route hands Valhalla the query string verbatim and returns its body byte for byte",
       %{conn: conn, bypass: bypass} do
    query = "json=" <> URI.encode_www_form(@request)
    # Odd spacing and key order on purpose: a decode and re-encode would change them.
    body =
      ~s({"trip": {"summary":{"time":600,"length":1.2},"legs":[{"shape":"abc"}],"status":0,"language":"de-DE"},  "alternates":[{"trip":{"summary":{"time":660}}}],"id":null})

    Bypass.expect_once(bypass, "GET", "/route", fn c ->
      assert c.query_string == query
      Plug.Conn.resp(c, 200, body)
    end)

    conn = get(conn, "/api/v1/valhalla/route?" <> query)

    assert conn.status == 200
    assert conn.resp_body == body
    assert ["application/json" <> _] = get_resp_header(conn, "content-type")
  end

  test "GET /api/v1/valhalla/route passes Valhalla's refusals through with its own status and reason",
       %{conn: conn, bypass: bypass} do
    body =
      ~s({"error_code":171,"error":"No suitable edges near location","status_code":400,"status":"Bad Request"})

    Bypass.expect_once(bypass, "GET", "/route", fn c -> Plug.Conn.resp(c, 400, body) end)

    conn = get(conn, "/api/v1/valhalla/route?json=%7B%7D")

    assert conn.status == 400
    assert conn.resp_body == body
  end

  test "GET /api/v1/valhalla/route reaches only Valhalla's /route", %{conn: conn, bypass: bypass} do
    Bypass.stub(bypass, "GET", "/isochrone", fn _c -> flunk("only /route is mirrored") end)
    assert conn |> get("/api/v1/valhalla/isochrone?json=%7B%7D") |> Map.get(:status) == 404
    Bypass.pass(bypass)
  end

  test "GET /api/v1/valhalla/route is a 503 when Valhalla cannot be reached", %{
    conn: conn,
    bypass: bypass
  } do
    Bypass.down(bypass)
    resp = conn |> get("/api/v1/valhalla/route?json=%7B%7D") |> json_response(503)
    assert resp["error"]["code"] == "UPSTREAM_UNAVAILABLE"
    # The message must not carry the internal Valhalla host and port.
    refute resp["error"]["message"] =~ "localhost"
  end

  test "GET /api/v1/valhalla/route keeps Valhalla's content type for non-JSON answers",
       %{conn: conn, bypass: bypass} do
    gpx = ~s(<?xml version="1.0"?><gpx version="1.1"><rte/></gpx>)

    Bypass.expect_once(bypass, "GET", "/route", fn c ->
      c
      |> Plug.Conn.put_resp_content_type("application/gpx+xml")
      |> Plug.Conn.resp(200, gpx)
    end)

    conn = get(conn, "/api/v1/valhalla/route?json=%7B%22format%22%3A%22gpx%22%7D")

    assert conn.status == 200
    assert conn.resp_body == gpx
    assert ["application/gpx+xml" <> _] = get_resp_header(conn, "content-type")
  end

  test "GET /api/v1/valhalla/route is a 504 when Valhalla is too slow", %{
    conn: conn,
    bypass: bypass
  } do
    System.put_env("VALHALLA_TIMEOUT", "100")
    on_exit(fn -> System.delete_env("VALHALLA_TIMEOUT") end)

    test_pid = self()

    # Hold the answer until the test has seen the 504, then let the handler go.
    Bypass.stub(bypass, "GET", "/route", fn c ->
      send(test_pid, {:held, self()})
      receive do: (:release -> :ok), after: (5_000 -> :ok)
      Plug.Conn.resp(c, 200, "{}")
    end)

    resp = conn |> get("/api/v1/valhalla/route?json=%7B%7D") |> json_response(504)
    assert resp["error"]["code"] == "UPSTREAM_TIMEOUT"
    refute resp["error"]["message"] =~ "localhost"
    assert_receive {:held, handler}
    send(handler, :release)
    Bypass.pass(bypass)
  end

  test "GET /api/v1/valhalla/route forwards raw JSON in the query, the form Valhalla's docs use",
       %{conn: conn, bypass: bypass} do
    Bypass.expect_once(bypass, "GET", "/route", fn c ->
      assert URI.decode_query(c.query_string) == %{"json" => ~s({"locations":[]})}
      Plug.Conn.resp(c, 400, ~s({"error_code":120}))
    end)

    conn = get(conn, ~s(/api/v1/valhalla/route?json={"locations":[]}))
    assert conn.status == 400
    assert conn.resp_body == ~s({"error_code":120})
  end

  test "GET /api/v1/valhalla/route serves a client that asks for GPX", %{
    conn: conn,
    bypass: bypass
  } do
    Bypass.expect_once(bypass, "GET", "/route", fn c ->
      c
      |> Plug.Conn.put_resp_content_type("application/gpx+xml")
      |> Plug.Conn.resp(200, "<gpx/>")
    end)

    conn =
      conn
      |> put_req_header("accept", "application/gpx+xml")
      |> get("/api/v1/valhalla/route?json=%7B%22format%22%3A%22gpx%22%7D")

    assert conn.status == 200
    assert conn.resp_body == "<gpx/>"
  end

  test "GET /api/v1/valhalla/route passes Valhalla's 5xx and an empty query through", %{
    conn: conn,
    bypass: bypass
  } do
    Bypass.expect_once(bypass, "GET", "/route", fn c ->
      assert c.query_string == ""

      c
      |> Plug.Conn.put_resp_content_type("text/plain")
      |> Plug.Conn.resp(500, "Failed to parse json request")
    end)

    conn = get(conn, "/api/v1/valhalla/route")
    assert conn.status == 500
    assert conn.resp_body == "Failed to parse json request"
  end

  test "GET /api/v1/valhalla/route leaves plus signs and already-encoded bytes as they are",
       %{conn: conn, bypass: bypass} do
    query = "json=%7B%22name%22%3A%22a+b%2Bc%25%22%7D&language=de-DE"

    Bypass.expect_once(bypass, "GET", "/route", fn c ->
      assert c.query_string == query
      Plug.Conn.resp(c, 200, "{}")
    end)

    assert conn |> get("/api/v1/valhalla/route?" <> query) |> Map.get(:status) == 200
  end
end
