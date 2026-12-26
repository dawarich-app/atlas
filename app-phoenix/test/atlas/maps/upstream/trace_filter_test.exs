defmodule Atlas.Maps.Upstream.TraceFilterTest do
  use ExUnit.Case, async: false
  alias Atlas.Maps.Upstream.{Client, Valhalla}

  setup do
    original = System.get_env("MAP_MATCH_FILTER_MODES")
    System.delete_env("MAP_MATCH_FILTER_MODES")

    on_exit(fn ->
      if original,
        do: System.put_env("MAP_MATCH_FILTER_MODES", original),
        else: System.delete_env("MAP_MATCH_FILTER_MODES")
    end)

    bypass = Bypass.open()

    Bypass.expect(bypass, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      Plug.Conn.resp(conn, 200, body)
    end)

    %{req: Client.build("http://localhost:#{bypass.port}")}
  end

  @opts [
    shape: [
      %{lat: 52.52, lon: 13.41, time: 1_600_000_000, accuracy: 6},
      %{lat: 52.51, lon: 13.42}
    ],
    trace_options: %{breakage_distance: 450}
  ]

  test "only configured map_snap modes request the fields consumed by MapMatch", %{req: req} do
    assert {:ok, before} = Valhalla.trace_attributes(req, @opts)
    refute Map.has_key?(before, "filters")
    System.put_env("MAP_MATCH_FILTER_MODES", "pedestrian, auto")
    assert {:ok, optimized} = Valhalla.trace_attributes(req, @opts)
    assert Map.delete(optimized, "filters") == before

    assert optimized["filters"] == %{
             "action" => "include",
             "attributes" =>
               ~w(shape edge.length edge.begin_shape_index edge.end_shape_index node.elapsed_time matched.point matched.type matched.edge_index matched.distance_along_edge matched.distance_from_trace_point confidence_score raw_score)
           }

    assert {:ok, %{"filters" => _}} =
             Valhalla.trace_attributes(req, Keyword.put(@opts, :mode, "pedestrian"))

    assert {:ok, bike} = Valhalla.trace_attributes(req, Keyword.put(@opts, :mode, "bicycle"))
    refute Map.has_key?(bike, "filters")
  end

  test "directions and alternative shape matching methods stay unchanged", %{req: req} do
    System.put_env("MAP_MATCH_FILTER_MODES", "auto")
    assert {:ok, route} = Valhalla.trace_route(req, @opts)
    assert route["directions_options"] == %{"units" => "kilometers"}
    refute Map.has_key?(route, "filters")

    for method <- ~w(edge_walk walk_or_snap) do
      assert {:ok, attrs} =
               Valhalla.trace_attributes(req, Keyword.put(@opts, :shape_match, method))

      refute Map.has_key?(attrs, "filters")
    end
  end
end
