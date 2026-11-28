defmodule Atlas.Control.RegionOutlinesTest do
  use ExUnit.Case, async: true
  alias Atlas.Control.RegionOutlines

  # Shoelace over [lon, lat] pairs: positive means counter-clockwise.
  defp signed_area(ring) do
    ring
    |> Enum.zip(tl(ring) ++ [hd(ring)])
    |> Enum.map(fn {[x1, y1], [x2, y2]} -> x1 * y2 - x2 * y1 end)
    |> Enum.sum()
  end

  test "simplifies, rounds, closes and keeps names" do
    wiggly = [{0.0, 0.0}, {1.0, 0.0001}, {2.0, 0.0}, {2.0, 2.0}, {0.0, 2.0}]

    %{"type" => "FeatureCollection", "features" => [f]} =
      RegionOutlines.collection(%{"gf:x" => [[wiggly]]})

    assert f["properties"] == %{"name" => "gf:x"}
    assert f["geometry"]["type"] == "MultiPolygon"
    [[ring]] = f["geometry"]["coordinates"]
    assert length(ring) == 5
    assert hd(ring) == List.last(ring)
    assert Enum.all?(List.flatten(ring), &(&1 == Float.round(&1 * 1.0, 3)))
  end

  test "winds exterior rings clockwise and holes counter-clockwise for d3" do
    ccw = [{0, 0}, {4, 0}, {4, 4}, {0, 4}]
    hole_cw = [{1, 1}, {1, 3}, {3, 3}, {3, 1}]
    %{"features" => [f]} = RegionOutlines.collection(%{"gf:x" => [[ccw, hole_cw]]})
    [[outer, hole]] = f["geometry"]["coordinates"]
    assert signed_area(outer) < 0
    assert signed_area(hole) > 0
  end

  test "drops rings that collapse and regions left empty, and sorts by name" do
    tiny = [{0, 0}, {0.001, 0}, {0.001, 0.001}, {0, 0.001}]
    square = [{0, 0}, {1, 0}, {1, 1}, {0, 1}]

    %{"features" => features} =
      RegionOutlines.collection(%{
        "gf:dot" => [[tiny]],
        "gf:b" => [[square]],
        "gf:a" => [[square]]
      })

    assert Enum.map(features, & &1["properties"]["name"]) == ["gf:a", "gf:b"]
  end

  test "writes compact JSON, creating the directory" do
    dir = Path.join(System.tmp_dir!(), "outlines_#{System.unique_integer([:positive])}")
    on_exit(fn -> File.rm_rf!(dir) end)
    path = Path.join(dir, "regions/outlines.json")
    collection = RegionOutlines.collection(%{"gf:a" => [[[{0, 0}, {1, 0}, {1, 1}, {0, 1}]]]})
    assert :ok = RegionOutlines.write(collection, path)
    assert path |> File.read!() |> Jason.decode!() == collection
    refute File.read!(path) =~ "\n"
  end
end
