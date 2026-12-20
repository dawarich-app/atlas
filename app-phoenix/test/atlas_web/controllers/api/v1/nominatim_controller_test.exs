defmodule AtlasWeb.Api.V1.NominatimControllerTest do
  use AtlasWeb.ConnCase, async: false

  setup do
    bypass = Bypass.open()
    env = ~w(NOMINATIM_URL NOMINATIM_COVERAGE_REGIONS NOMINATIM_TIMEOUT PHOTON_URL)
    previous = Map.new(env, &{&1, System.get_env(&1)})

    on_exit(fn ->
      for {key, value} <- previous do
        if value, do: System.put_env(key, value), else: System.delete_env(key)
      end
    end)

    System.delete_env("PHOTON_URL")
    System.delete_env("NOMINATIM_COVERAGE_REGIONS")
    System.put_env("NOMINATIM_URL", "http://localhost:#{bypass.port}/")
    {:ok, bypass: bypass}
  end

  test "mirrors native parameters, content types, language and bodies without client credentials",
       %{conn: conn, bypass: bypass} do
    for {path, query, type, body} <- [
          {"search", "city=S%C3%A3o+Paulo&format=jsonv2&addressdetails=1", "application/json",
           ~s([ {"place_id":1} ])},
          {"reverse", "lat=52&lon=13&zoom=10&format=geojson&polygon_geojson=1",
           "application/geo+json", ~s({"features":[]})},
          {"lookup", "osm_ids=R1,W2&format=xml", "text/xml", "<lookupresults/>"},
          {"status", "", "text/plain", "OK"}
        ] do
      Bypass.expect_once(bypass, "GET", "/" <> path, fn c ->
        assert c.query_string == query
        assert get_req_header(c, "accept-language") == ["de-DE,de;q=0.9"]
        assert get_req_header(c, "authorization") == []
        assert get_req_header(c, "x-api-key") == []
        c |> put_resp_header("content-type", type) |> resp(200, body)
      end)

      result =
        conn
        |> put_req_header("accept", type)
        |> put_req_header("accept-language", "de-DE,de;q=0.9")
        |> put_req_header("authorization", "Bearer private")
        |> put_req_header("x-api-key", "private")
        |> get("/api/v1/nominatim/#{path}?#{query}")

      assert result.status == 200
      assert result.resp_body == body
      assert get_resp_header(result, "content-type") == [type]
      assert get_resp_header(result, "vary") == ["Accept-Language"]
    end
  end

  test "only exposes the four read endpoints and rejects JSONP", %{conn: conn} do
    assert get(conn, "/api/v1/nominatim/details").status == 404
    assert get(conn, "/api/v1/nominatim/search?q=Berlin&debug=1").status == 400
    assert get(conn, "/api/v1/nominatim/search?q=Berlin&json_callback=cb").status == 400
  end

  test "native errors are preserved and transport errors hide server details", %{
    conn: conn,
    bypass: bypass
  } do
    Bypass.expect_once(bypass, "GET", "/lookup", fn c -> resp(c, 400, "Invalid ID") end)
    assert response(get(conn, "/api/v1/nominatim/lookup"), 400) == "Invalid ID"
    Bypass.down(bypass)
    result = get(conn, "/api/v1/nominatim/search?q=test")
    assert json_response(result, 503)["error"]["code"] == "UPSTREAM_UNAVAILABLE"
    refute result.resp_body =~ "localhost"
  end

  test "a blank URL disables only Nominatim, even with declared coverage", %{conn: conn} do
    System.put_env("NOMINATIM_URL", "  ")
    System.put_env("NOMINATIM_COVERAGE_REGIONS", "Worldwide")

    assert json_response(get(conn, "/api/v1/nominatim/search?q=test"), 501)["error"]["code"] ==
             "NOMINATIM_DISABLED"

    for path <- ~w(health coverage) do
      caps = json_response(get(conn, "/api/v1/" <> path), 200)["data"]["capabilities"]
      refute Map.has_key?(caps, "nominatim")
      assert Map.has_key?(caps, "geocoding")
    end
  end

  test "native status zero indicates readiness independently of Photon and region labels",
       %{conn: conn, bypass: bypass} do
    Bypass.stub(bypass, "GET", "/status", fn c ->
      assert c.query_string == "format=json"
      c |> put_resp_content_type("application/json") |> resp(200, ~s({"status":0,"message":"OK"}))
    end)

    health = json_response(get(conn, "/api/v1/health"), 200)["data"]["capabilities"]
    assert health["nominatim"] == "up"
    assert health["geocoding"] == "down"
    assert coverage(conn)["coverage_status"] == "unknown"
    System.put_env("NOMINATIM_COVERAGE_REGIONS", " Germany,France,Germany ")

    assert %{
             "available" => true,
             "regions" => ["Germany", "France"],
             "coverage_status" => "known"
           } = coverage(conn)
  end

  test "a database failure with HTTP 200 counts as down", %{conn: conn, bypass: bypass} do
    Bypass.expect_once(bypass, "GET", "/status", fn c ->
      c |> put_resp_content_type("application/json") |> resp(200, ~s({"status":700}))
    end)

    assert %{"available" => false, "status" => "down"} = coverage(conn)
  end

  test "a server accepting TCP without replying returns a bounded timeout", %{conn: conn} do
    {:ok, listener} = :gen_tcp.listen(0, ip: {127, 0, 0, 1}, active: false)
    {:ok, port} = :inet.port(listener)
    System.put_env("NOMINATIM_URL", "http://127.0.0.1:#{port}")
    System.put_env("NOMINATIM_TIMEOUT", "100")

    try do
      result = get(conn, "/api/v1/nominatim/search?q=Berlin")
      assert json_response(result, 504)["error"]["code"] == "UPSTREAM_TIMEOUT"
    after
      :gen_tcp.close(listener)
    end
  end

  test "malformed URLs and credentials never enable the mirror", %{conn: conn} do
    for url <- [
          "bad",
          "file:///tmp",
          "https://user@host",
          "http://host/?x=1",
          "http://host/#frag"
        ] do
      System.put_env("NOMINATIM_URL", url)
      assert get(conn, "/api/v1/nominatim/status").status == 501
    end
  end

  test "an unreachable instance degrades health and retains declared regions", %{
    conn: conn,
    bypass: bypass
  } do
    for service <- ["photon", "valhalla", "overpass", Atlas.Settings.transit_backend()] do
      Atlas.Repo.insert!(%Atlas.Control.Service{name: service, profile: "x", status: :ready})
    end

    System.put_env("NOMINATIM_COVERAGE_REGIONS", "Germany")
    Bypass.down(bypass)
    health = json_response(get(conn, "/api/v1/health"), 200)["data"]
    assert health["status"] == "degraded"
    assert health["capabilities"]["geocoding"] == "up"
    assert %{"available" => false, "regions" => ["Germany"]} = coverage(conn)
  end

  test "a nested service URL works and redirects stay on the upstream", %{
    conn: conn,
    bypass: bypass
  } do
    System.put_env("NOMINATIM_URL", "http://localhost:#{bypass.port}/geo/")

    Bypass.expect_once(bypass, "GET", "/geo/search", fn c ->
      assert c.query_string == "q=Berlin&layer=address&layer=poi"
      c |> put_resp_header("location", "/other") |> resp(302, "")
    end)

    assert get(conn, "/api/v1/nominatim/search?q=Berlin&layer=address&layer=poi").status == 302
  end

  defp coverage(conn) do
    json_response(get(conn, "/api/v1/coverage"), 200)["data"]["capabilities"]["nominatim"]
  end
end
