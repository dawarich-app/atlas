defmodule AtlasWeb.Api.V1.MotisControllerTest do
  use AtlasWeb.ConnCase, async: false

  setup do
    bypass = Bypass.open()
    previous = System.get_env("MOTIS_URL")
    System.put_env("MOTIS_URL", "http://localhost:#{bypass.port}")

    on_exit(fn ->
      if previous, do: System.put_env("MOTIS_URL", previous), else: System.delete_env("MOTIS_URL")
    end)

    Atlas.Settings.set("transit_backend", "motis")
    {:ok, bypass: bypass}
  end

  @paths ~w(/api/v6/map/stops /api/v6/map/trips /api/v6/stoptimes /api/v6/trip /api/v6/plan)

  test "every mirrored path hands MOTIS the query verbatim and returns its body byte for byte",
       %{conn: conn, bypass: bypass} do
    query = "min=52.5,13.4&max=52.51,13.42&stopId=vbb_de%3A11000%3A900003201%3A%3A2&n=20"
    # Odd spacing, key order and MOTIS-only fields on purpose: a re-encode would change them.
    body =
      ~s({"stopTimes": [{"source":"/input/feed.zip/stop_times.txt:1","place":{"stopId":"other"}}],"nextPageCursor":"c"})

    for path <- @paths do
      Bypass.expect_once(bypass, "GET", path, fn c ->
        assert c.query_string == query
        c |> Plug.Conn.put_resp_content_type("application/json") |> Plug.Conn.resp(200, body)
      end)

      conn = get(conn, "/api/v1/motis" <> path <> "?" <> query)

      assert conn.status == 200, path
      assert conn.resp_body == body, path
      assert ["application/json" <> _] = get_resp_header(conn, "content-type")
    end
  end

  test "MOTIS's own refusals keep their status and body", %{conn: conn, bypass: bypass} do
    Bypass.expect_once(bypass, "GET", "/api/v6/map/trips", fn c ->
      Plug.Conn.resp(c, 422, ~s({"error":"too many trips"}))
    end)

    conn = get(conn, "/api/v1/motis/api/v6/map/trips?min=52.5,13.4&max=52.51,13.42&zoom=11")
    assert conn.status == 422
    assert conn.resp_body == ~s({"error":"too many trips"})
  end

  test "departure boards are never cached", %{conn: conn, bypass: bypass} do
    Bypass.expect_once(bypass, "GET", "/api/v6/stoptimes", fn c ->
      Plug.Conn.resp(c, 200, "{}")
    end)

    conn = get(conn, "/api/v1/motis/api/v6/stoptimes?stopId=a")
    assert get_resp_header(conn, "cache-control") == ["no-store"]
  end

  test "only the listed MOTIS paths are mirrored, and the old transport routes are gone", %{
    conn: conn,
    bypass: bypass
  } do
    Bypass.stub(bypass, "GET", "/api/v6/one-to-all", fn _c -> flunk("not mirrored") end)
    assert conn |> get("/api/v1/motis/api/v6/one-to-all?one=a") |> Map.get(:status) == 404

    assert conn |> get("/api/v1/transport/stops?bbox=13.4,52.5,13.42,52.51") |> Map.get(:status) ==
             404

    Bypass.pass(bypass)
  end

  test "map areas larger than a city are refused before MOTIS is asked", %{conn: conn} do
    for path <- ~w(/api/v6/map/stops /api/v6/map/trips) do
      resp =
        conn
        |> get("/api/v1/motis" <> path <> "?min=52.0,13.0&max=53.0,14.0")
        |> json_response(422)

      assert resp["error"]["code"] == "VALIDATION_ERROR"
    end
  end

  test "an area of exactly the limit reaches MOTIS despite float rounding", %{
    conn: conn,
    bypass: bypass
  } do
    # 52.6 - 52.4 is 0.20000000000000284 in floats, so 0.2 × 0.2 lands just above 0.04.
    Bypass.expect_once(bypass, "GET", "/api/v6/map/trips", fn c ->
      Plug.Conn.resp(c, 422, ~s({"error":"too many trips"}))
    end)

    conn = get(conn, "/api/v1/motis/api/v6/map/trips?min=52.40,13.20&max=52.60,13.40")
    assert conn.resp_body == ~s({"error":"too many trips"})
  end

  test "an OTP deployment answers 501 instead of reaching MOTIS", %{conn: conn, bypass: bypass} do
    Atlas.Settings.set("transit_backend", "otp")

    Bypass.stub(bypass, "GET", "/api/v6/stoptimes", fn _c -> flunk("MOTIS is not the backend") end)

    resp = conn |> get("/api/v1/motis/api/v6/stoptimes?stopId=a") |> json_response(501)
    assert resp["error"]["code"] == "TRANSPORT_UNSUPPORTED"
    Bypass.pass(bypass)
  end

  test "an unreachable MOTIS is a 503 that does not name its host", %{conn: conn, bypass: bypass} do
    Bypass.down(bypass)
    resp = conn |> get("/api/v1/motis/api/v6/trip?tripId=a") |> json_response(503)
    assert resp["error"]["code"] == "UPSTREAM_UNAVAILABLE"
    refute resp["error"]["message"] =~ "localhost"
  end

  test "a MOTIS that does not answer in time is a 504", %{conn: conn, bypass: bypass} do
    System.put_env("MOTIS_TIMEOUT", "100")
    on_exit(fn -> System.delete_env("MOTIS_TIMEOUT") end)
    test_pid = self()

    Bypass.stub(bypass, "GET", "/api/v6/trip", fn c ->
      send(test_pid, {:held, self()})
      receive do: (:release -> :ok), after: (5_000 -> :ok)
      Plug.Conn.resp(c, 200, "{}")
    end)

    resp = conn |> get("/api/v1/motis/api/v6/trip?tripId=a") |> json_response(504)
    assert resp["error"]["code"] == "UPSTREAM_TIMEOUT"
    assert_receive {:held, handler}
    send(handler, :release)
    Bypass.pass(bypass)
  end
end
