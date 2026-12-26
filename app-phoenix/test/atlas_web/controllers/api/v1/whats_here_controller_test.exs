defmodule AtlasWeb.Api.V1.WhatsHereControllerTest do
  use AtlasWeb.ConnCase, async: false

  setup do
    bypass = Bypass.open()
    System.put_env("PHOTON_URL", "http://localhost:#{bypass.port}")
    System.put_env("PLACEHOLDER_URL", "http://localhost:#{bypass.port}")
    System.put_env("OVERPASS_URL", "http://localhost:#{bypass.port}")

    on_exit(fn ->
      Enum.each(["PHOTON_URL", "PLACEHOLDER_URL", "OVERPASS_URL"], &System.delete_env/1)
    end)

    {:ok, bypass: bypass}
  end

  test "GET /api/v1/whats-here returns here + admin + nearby", %{conn: conn, bypass: bypass} do
    Bypass.expect(bypass, fn c ->
      case c.request_path do
        "/reverse" ->
          Plug.Conn.resp(
            c,
            200,
            ~s({"features":[{"geometry":{"coordinates":[13.4,52.5]},"properties":{"name":"BG","city":"Berlin","country":"Germany"}}]})
          )

        "/api/interpreter" ->
          Plug.Conn.resp(
            c,
            200,
            Jason.encode!(%{
              elements: [
                %{type: "node", id: 1, lat: 52.5, lon: 13.4},
                %{type: "way", id: 2, center: %{lat: 52.51, lon: 13.41}, tags: %{shop: "books"}},
                %{
                  type: "relation",
                  id: 3,
                  center: %{lat: 52.52, lon: 13.42},
                  tags: %{name: "Park"}
                }
              ]
            })
          )

        "/parser/search" ->
          Plug.Conn.resp(c, 200, "[]")
      end
    end)

    resp = conn |> get(~p"/api/v1/whats-here?lat=52.5&lon=13.4&radius=300") |> json_response(200)

    assert resp["data"]["here"]["name"] == "BG"

    assert resp["data"]["nearby"] == [
             %{"id" => "node/1", "coords" => %{"lat" => 52.5, "lon" => 13.4}, "tags" => %{}},
             %{
               "id" => "way/2",
               "coords" => %{"lat" => 52.51, "lon" => 13.41},
               "tags" => %{"shop" => "books"}
             },
             %{
               "id" => "relation/3",
               "coords" => %{"lat" => 52.52, "lon" => 13.42},
               "tags" => %{"name" => "Park"}
             }
           ]

    assert resp["meta"]["upstream"] == "ok"
    assert resp["meta"]["radius"] == 300
  end

  test "GET /api/v1/whats-here returns 400 without lat/lon", %{conn: conn} do
    resp = conn |> get(~p"/api/v1/whats-here") |> json_response(400)
    assert resp["error"]["code"] == "MISSING_PARAM"
  end

  test "GET /api/v1/whats-here returns 422 VALIDATION_ERROR when lat is non-numeric", %{
    conn: conn
  } do
    resp = conn |> get(~p"/api/v1/whats-here?lat=abc&lon=13.4") |> json_response(422)
    assert resp["error"]["code"] == "VALIDATION_ERROR"
    assert resp["error"]["message"] =~ "lat"
  end

  test "GET /api/v1/whats-here returns 502 when Overpass returns 500", %{
    conn: conn,
    bypass: bypass
  } do
    Bypass.expect(bypass, fn c ->
      case c.request_path do
        "/reverse" ->
          Plug.Conn.resp(
            c,
            200,
            ~s({"features":[{"geometry":{"coordinates":[13.4,52.5]},"properties":{"name":"BG"}}]})
          )

        "/api/interpreter" ->
          Plug.Conn.resp(c, 500, "boom")

        "/parser/search" ->
          Plug.Conn.resp(c, 200, "[]")
      end
    end)

    resp = conn |> get(~p"/api/v1/whats-here?lat=52.5&lon=13.4") |> json_response(502)
    assert resp["error"]["code"] == "UPSTREAM_ERROR"
  end
end
