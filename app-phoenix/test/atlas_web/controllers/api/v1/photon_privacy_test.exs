defmodule AtlasWeb.Api.V1.PhotonPrivacyTest do
  use AtlasWeb.ConnCase, async: false

  import ExUnit.CaptureLog

  @query "atlas-synthetic-needle-8jq2"
  @lat "12.346731"
  @lon "-34.567394"
  @empty ~s({"type":"FeatureCollection","features":[]})

  setup do
    bypass = Bypass.open()
    previous = System.get_env("PHOTON_URL")
    old_level = Logger.level()
    Logger.configure(level: :debug)
    System.put_env("PHOTON_URL", "http://127.0.0.1:#{bypass.port}")

    on_exit(fn ->
      Logger.configure(level: old_level)

      if previous,
        do: System.put_env("PHOTON_URL", previous),
        else: System.delete_env("PHOTON_URL")
    end)

    %{bypass: bypass}
  end

  test "search, reverse refusal and connection failure do not log input, even at debug level",
       %{bypass: bypass} do
    Bypass.expect_once(bypass, "GET", "/api", fn conn ->
      assert conn.query_string == "q=#{@query}"
      Plug.Conn.resp(conn, 200, @empty)
    end)

    Bypass.expect_once(bypass, "GET", "/reverse", fn conn ->
      assert conn.query_string == "lat=#{@lat}&lon=#{@lon}"
      Plug.Conn.resp(conn, 400, ~s({"message":"invalid"}))
    end)

    log =
      capture_log(fn ->
        assert get(build_conn(), "/api/v1/photon/api?q=#{@query}").status == 200
        assert get(build_conn(), "/api/v1/photon/reverse?lat=#{@lat}&lon=#{@lon}").status == 400
        Bypass.down(bypass)
        failed = get(build_conn(), "/api/v1/photon/api?q=#{@query}")

        assert json_response(failed, 503)["error"] == %{
                 "code" => "UPSTREAM_UNAVAILABLE",
                 "message" => "Photon is unreachable."
               }

        refute failed.resp_body =~ @query
      end)

    for marker <- [@query, @lat, @lon], do: refute(log =~ marker)
  end

  test "both HTTP hops prevent storing success, refusal and transport error responses",
       %{bypass: bypass} do
    owner = self()

    for {path, status} <- [{"/api", 200}, {"/reverse", 429}] do
      Bypass.expect_once(bypass, "GET", path, fn conn ->
        send(owner, {path, Plug.Conn.get_req_header(conn, "cache-control")})
        Plug.Conn.resp(conn, status, @empty)
      end)
    end

    ok = get(build_conn(), "/api/v1/photon/api?q=#{@query}")
    limited = get(build_conn(), "/api/v1/photon/reverse?lat=#{@lat}&lon=#{@lon}")
    Bypass.down(bypass)
    failed = get(build_conn(), "/api/v1/photon/api?q=#{@query}")
    assert [ok.status, limited.status, failed.status] == [200, 429, 503]

    for response <- [ok, limited, failed] do
      assert get_resp_header(response, "cache-control") == ["private, no-store"]
    end

    assert_received {"/api", ["no-store"]}
    assert_received {"/reverse", ["no-store"]}
  end

  test "does not follow a Photon redirect or log its location", %{bypass: bypass} do
    owner = self()

    Bypass.expect_once(bypass, "GET", "/api", fn conn ->
      conn
      |> Plug.Conn.put_resp_header("location", "/next?original=#{@query}")
      |> Plug.Conn.resp(302, "")
    end)

    Bypass.stub(bypass, "GET", "/next", fn conn ->
      send(owner, :redirect_followed)
      Plug.Conn.resp(conn, 200, @empty)
    end)

    {conn, log} = with_log(fn -> get(build_conn(), "/api/v1/photon/api?q=test") end)
    refute_received :redirect_followed
    refute log =~ @query
    refute conn.resp_body =~ @query
    assert get_resp_header(conn, "location") == []
    assert conn.status == 503
  end
end
