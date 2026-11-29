defmodule Atlas.Control.CatalogContainmentTest do
  use ExUnit.Case, async: true
  alias Atlas.Control.CatalogContainment

  defp rect(x0, y0, x1, y1), do: [[[{x0, y0}, {x1, y0}, {x1, y1}, {x0, y1}]]]
  defp gf(name, parent), do: %{"name" => name, "parent" => parent, "source" => "geofabrik"}
  defp city(name, parent), do: %{"name" => name, "parent" => parent, "source" => "bbbike"}

  test "within lists every region whose extract contains the entry" do
    entries = [
      gf("gf:europe", nil),
      gf("gf:germany", "gf:europe"),
      gf("gf:netherlands", "gf:europe"),
      gf("gf:brandenburg", "gf:germany"),
      # Geofabrik buffers each extract on its own, so a child can poke past its parent.
      gf("gf:bayern", "gf:germany"),
      city("bbbike:berlin", "gf:germany"),
      city("bbbike:aachen", "gf:germany"),
      gf("gf:no-shape", "gf:germany")
    ]

    shapes = %{
      "gf:europe" => rect(0, 0, 100, 100),
      "gf:germany" => rect(10, 10, 30, 30),
      "gf:netherlands" => rect(5, 10, 10, 30),
      "gf:brandenburg" => rect(20, 20, 30, 30),
      "gf:bayern" => rect(15, 9, 25, 15),
      "bbbike:berlin" => rect(24, 24, 26, 26),
      "bbbike:aachen" => rect(9, 15, 11, 16)
    }

    within =
      entries |> CatalogContainment.annotate(shapes) |> Map.new(&{&1["name"], &1["within"]})

    assert within["bbbike:berlin"] == ["gf:brandenburg", "gf:europe", "gf:germany"]
    # Crosses the border: listed under Germany for browsing, but not inside it.
    assert within["bbbike:aachen"] == ["gf:europe"]
    assert within["gf:bayern"] == ["gf:europe", "gf:germany"]
    assert within["gf:no-shape"] == ["gf:europe", "gf:germany"]
    assert within["gf:europe"] == []

    bbox = entries |> CatalogContainment.annotate(shapes) |> Map.new(&{&1["name"], &1["bbox"]})
    assert bbox["bbbike:berlin"] == [24, 24, 26, 26]
    assert bbox["gf:no-shape"] == nil
  end

  test "a region split by the antimeridian gets the bbox of its largest part, not the world" do
    # Contiguous US-like block plus a small island part just across 180°.
    us = [
      [[{-125.0, 25.0}, {-67.0, 25.0}, {-67.0, 49.0}, {-125.0, 49.0}]],
      [[{172.0, 52.0}, {180.0, 52.0}, {180.0, 54.0}, {172.0, 54.0}]]
    ]

    [entry] = CatalogContainment.annotate([gf("gf:us", nil)], %{"gf:us" => us})
    assert entry["bbox"] == [-125.0, 25.0, -67.0, 49.0]
  end
end
