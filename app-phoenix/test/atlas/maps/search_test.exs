defmodule Atlas.Maps.SearchTest do
  use ExUnit.Case, async: false
  alias Atlas.Maps.{Result, Search}

  setup do
    bypass = Bypass.open()
    photon_url = "http://localhost:#{bypass.port}"
    System.put_env("PHOTON_URL", photon_url)
    System.put_env("PHOTON_TIMEOUT", "1000")
    System.put_env("PLACEHOLDER_URL", photon_url)
    System.put_env("LIBPOSTAL_URL", photon_url)
    on_exit(fn -> System.delete_env("PHOTON_URL") end)
    {:ok, bypass: bypass}
  end

  test "autocomplete returns features + upstream_status=ok on Photon success", %{bypass: bypass} do
    Bypass.expect(bypass, fn conn ->
      case conn.request_path do
        "/parser" ->
          Plug.Conn.resp(conn, 200, ~s([{"label":"city","value":"berlin"}]))

        "/api" ->
          Plug.Conn.resp(
            conn,
            200,
            ~s({"features":[{"type":"Feature","geometry":{"type":"Point","coordinates":[13.4,52.5]},"properties":{"name":"Berlin","city":"Berlin","country":"Germany","osm_id":1,"osm_type":"R","osm_key":"place","osm_value":"city"}}]})
          )

        "/parser/search" ->
          Plug.Conn.resp(conn, 200, "[]")
      end
    end)

    {:ok, %Result{features: features, upstream_status: "ok"}} =
      Search.autocomplete(%{query: "berlin", limit: 5})

    assert [%{name: "Berlin", coords: %{lat: 52.5, lon: 13.4}}] = features
  end

  test "autocomplete returns {:error, %Unavailable{}} when Photon down", %{bypass: bypass} do
    Bypass.down(bypass)

    assert {:error, %Atlas.Maps.Upstream.Client.Unavailable{}} =
             Search.autocomplete(%{query: "berlin", limit: 5})
  end

  test "autocomplete normalizes Photon GeoJSON into Atlas feature shape", %{bypass: bypass} do
    Bypass.expect(bypass, fn conn ->
      case conn.request_path do
        "/parser" ->
          Plug.Conn.resp(conn, 200, ~s([{"label":"x","value":"berlin"}]))

        "/api" ->
          Plug.Conn.resp(
            conn,
            200,
            ~s({"features":[{"geometry":{"coordinates":[13.4,52.5]},"properties":{"osm_id":1,"osm_type":"R","name":"Berlin","city":"Berlin","state":"Berlin","country":"Germany","postcode":"10115","osm_key":"place","osm_value":"city"}}]})
          )

        "/parser/search" ->
          Plug.Conn.resp(conn, 200, "[]")
      end
    end)

    {:ok, %Result{features: [feature]}} = Search.autocomplete(%{query: "berlin", limit: 5})
    assert feature.id == "R:1"
    assert feature.label == "Berlin, Germany"
    assert feature.type == "city"

    assert feature.admin == %{
             country: "Germany",
             state: "Berlin",
             city: "Berlin",
             postcode: "10115"
           }
  end

  test "autocomplete label includes state component and dedupes via uniq", %{bypass: bypass} do
    Bypass.expect(bypass, fn conn ->
      case conn.request_path do
        "/parser" ->
          Plug.Conn.resp(conn, 200, ~s([{"label":"x","value":"mitte"}]))

        "/api" ->
          Plug.Conn.resp(
            conn,
            200,
            ~s({"features":[{"geometry":{"coordinates":[13.4,52.5]},"properties":{"osm_id":2,"osm_type":"R","name":"Mitte","city":"Berlin","state":"Berlin","country":"Germany","osm_key":"place","osm_value":"suburb"}}]})
          )

        "/parser/search" ->
          Plug.Conn.resp(conn, 200, "[]")
      end
    end)

    {:ok, %Result{features: [feature]}} = Search.autocomplete(%{query: "mitte", limit: 5})
    assert feature.label == "Mitte, Berlin, Germany"
  end

  test "autocomplete features carry the canonical address + match_type fields", %{bypass: bypass} do
    Bypass.expect(bypass, fn conn ->
      case conn.request_path do
        "/parser" ->
          Plug.Conn.resp(conn, 200, ~s([{"label":"x","value":"x"}]))

        "/api" ->
          Plug.Conn.resp(
            conn,
            200,
            ~s({"features":[{"geometry":{"coordinates":[13.4,52.5]},"properties":{"osm_type":"W","osm_id":1,"name":"X","street":"Main","city":"Berlin","country":"Germany"}}]})
          )

        "/parser/search" ->
          Plug.Conn.resp(conn, 200, "[]")
      end
    end)

    {:ok, result} = Atlas.Maps.Search.autocomplete(%{query: "x", limit: 5})
    [feature | _] = result.features
    assert feature.match_type == "street"
    assert feature.address[:street] == "Main"
    assert feature.confidence == nil
    assert feature.admin[:city] == "Berlin"
  end

  test "complete Photon results keep their order and need no Placeholder lookup", %{
    bypass: bypass
  } do
    places = [
      place(2, %{city: "Berlin", country: "DE"}),
      place(1, %{city: "Paris", country: "FR"})
    ]

    stub_search(bypass, places)

    assert {:ok, :forward, %Result{features: features}} =
             Atlas.Maps.Geocode.lookup(%{query: "station", lang: "de", limit: 2})

    assert Enum.map(features, & &1.id) == ["W:2", "W:1"]

    assert Enum.map(features, & &1.admin) == [
             %{city: "Berlin", country: "DE"},
             %{city: "Paris", country: "FR"}
           ]
  end

  test "only incomplete results ask Placeholder and Photon fields win", %{bypass: bypass} do
    stub_search(bypass, [
      place(1, %{country: "DE"}),
      place(2, %{city: "Paris", country: "FR"}),
      place(3, %{city: "Bonn"})
    ])

    parent = self()

    Bypass.expect(bypass, "GET", "/parser/search", fn conn ->
      params = Plug.Conn.fetch_query_params(conn).query_params
      send(parent, {:lookup, params["text"], params["lang"]})

      Plug.Conn.resp(
        conn,
        200,
        ~s([{"lineage":[{"locality":{"name":"Berlin"},"country":{"name":"Germany"}}]}])
      )
    end)

    assert {:ok, %Result{features: features}} =
             Search.autocomplete(%{query: "station", lang: "de", limit: 3})

    assert Enum.map(features, & &1.id) == ["W:1", "W:2", "W:3"]

    assert Enum.map(features, & &1.admin) == [
             %{city: "Berlin", country: "DE"},
             %{city: "Paris", country: "FR"},
             %{city: "Bonn", country: "Germany"}
           ]

    assert_received {:lookup, "Station 1", "de"}
    assert_received {:lookup, "Station 3", "de"}
    refute_received {:lookup, _, _}
  end

  test "empty and unrecognized features return an empty list", %{bypass: bypass} do
    stub_search(bypass, [%{}])
    assert {:ok, %Result{features: []}} = Search.autocomplete(%{query: "station", limit: 5})
  end

  defp place(id, admin) do
    %{
      geometry: %{coordinates: [13.4, 52.5]},
      properties: Map.merge(admin, %{osm_type: "W", osm_id: id, name: "Station #{id}"})
    }
  end

  defp stub_search(bypass, places) do
    Bypass.expect_once(bypass, "GET", "/parser", &Plug.Conn.resp(&1, 200, "[]"))

    Bypass.expect_once(
      bypass,
      "GET",
      "/api",
      &Plug.Conn.resp(&1, 200, Jason.encode!(%{features: places}))
    )
  end
end
