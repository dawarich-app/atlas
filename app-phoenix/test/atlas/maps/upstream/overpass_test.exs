defmodule Atlas.Maps.Upstream.OverpassTest do
  use ExUnit.Case, async: true
  alias Atlas.Maps.Upstream.{Client, Overpass}

  setup do
    bypass = Bypass.open()
    {:ok, bypass: bypass, req: Client.build("http://localhost:#{bypass.port}")}
  end

  test "around/2 POSTs Overpass QL with around clause", %{bypass: bypass, req: req} do
    Bypass.expect_once(bypass, "POST", "/api/interpreter", fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)

      assert body ==
               "[out:json][timeout:25];node(around:200,52.5,13.4)->.n;" <>
                 "way(around:200,52.5,13.4)->.w;.n out body;" <>
                 "(.w;rel(bn.n);rel(bw.w););out tags center;"

      Plug.Conn.resp(conn, 200, ~s({"elements":[]}))
    end)

    assert {:ok, %{"elements" => []}} = Overpass.around(req, lat: 52.5, lon: 13.4, radius: 200)
  end

  test "around/2 rejects incomplete results even with HTTP 200", %{bypass: bypass, req: req} do
    Bypass.expect_once(bypass, "POST", "/api/interpreter", fn conn ->
      Plug.Conn.resp(
        conn,
        200,
        ~s({"elements":[{"type":"node","id":1}],"remark":"runtime error: Query timed out"})
      )
    end)

    assert {:error, %Client.Unavailable{}} =
             Overpass.around(req, lat: 52.5, lon: 13.4, radius: 30)
  end

  test "around/2 includes osm_tag filters when provided", %{bypass: bypass, req: req} do
    Bypass.expect_once(bypass, "POST", "/api/interpreter", fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      assert body =~ ~s(node["amenity"="cafe"])
      Plug.Conn.resp(conn, 200, ~s({"elements":[]}))
    end)

    Overpass.around(req, lat: 52.5, lon: 13.4, radius: 200, osm_tags: ["amenity:cafe"])
  end
end
