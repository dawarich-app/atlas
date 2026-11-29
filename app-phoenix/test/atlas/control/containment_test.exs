defmodule Atlas.Control.ContainmentTest do
  use ExUnit.Case, async: true
  alias Atlas.Control.Containment

  defp rect(x0, y0, x1, y1), do: [[{x0, y0}, {x1, y0}, {x1, y1}, {x0, y1}]]

  test "a shape inside another is contained, an overlapping one is not" do
    assert Containment.contains?([rect(0, 0, 10, 10)], [rect(2, 2, 4, 4)])
    refute Containment.contains?([rect(0, 0, 10, 10)], [rect(8, 8, 12, 12)])
    refute Containment.contains?([rect(2, 2, 4, 4)], [rect(0, 0, 10, 10)])
    refute Containment.contains?([rect(0, 0, 1, 1)], [rect(5, 5, 6, 6)])
  end

  test "a rectangle spanning the notch of a U is not contained though all its corners are" do
    u = [[{0, 0}, {10, 0}, {10, 10}, {7, 10}, {7, 3}, {3, 3}, {3, 10}, {0, 10}]]
    assert Containment.contains?([u], [rect(1, 1, 9, 2)])
    refute Containment.contains?([u], [rect(1, 8, 9, 9)])
  end

  test "a hole in the container excludes what overlaps or sits inside it" do
    holed = [hd(rect(0, 0, 10, 10)), [{4, 4}, {6, 4}, {6, 6}, {4, 6}]]
    assert Containment.contains?([holed], [rect(1, 1, 2, 2)])
    refute Containment.contains?([holed], [rect(4.5, 4.5, 5.5, 5.5)])
    refute Containment.contains?([holed], [rect(3, 3, 7, 7)])
  end

  test "every part of a multipolygon must lie inside the container" do
    islands = [rect(0, 0, 4, 4), rect(6, 0, 10, 4)]
    assert Containment.contains?(islands, [rect(1, 1, 2, 2), rect(7, 1, 8, 2)])
    refute Containment.contains?(islands, [rect(1, 1, 2, 2), rect(4.5, 1, 5.5, 2)])
    # Bridging the gap between two islands leaves the container.
    refute Containment.contains?(islands, [rect(1, 1, 9, 2)])
  end

  test "GeoJSON and BBBike .poly shapes parse into rings" do
    assert Containment.from_geojson(%{
             "type" => "Polygon",
             "coordinates" => [[[0, 0], [1, 0], [1, 1], [0, 0]]]
           }) == [[[{0, 0}, {1, 0}, {1, 1}, {0, 0}]]]

    assert [[[{0, 0}, {2, 0} | _]]] =
             Containment.from_geojson(%{
               "type" => "MultiPolygon",
               "coordinates" => [[[[0, 0], [2, 0], [2, 2], [0, 0]]]]
             })

    poly = "Basel\n1\n   7.25  47.24\n   8.09  47.24\n   8.09  47.83\nEND\nEND\n"
    assert Containment.from_poly(poly) == [[[{7.25, 47.24}, {8.09, 47.24}, {8.09, 47.83}]]]
  end
end
