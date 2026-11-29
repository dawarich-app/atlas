defmodule Atlas.Control.CatalogJsonTest do
  use ExUnit.Case, async: true
  alias Atlas.Control.{CatalogFixups, CatalogGenerator}

  @path Path.join(:code.priv_dir(:atlas), "regions/catalog.json")

  @tag :catalog_artifact
  test "committed catalog.json is present and valid" do
    if File.exists?(@path) do
      entries = @path |> File.read!() |> Jason.decode!()
      assert is_list(entries) and length(entries) > 100
      assert CatalogGenerator.validate(entries) == :ok
      assert Enum.all?(entries, &(&1["kind"] in ~w(continent country subregion city)))
      assert CatalogFixups.apply(entries) == entries

      within = Map.new(entries, &{&1["name"], &1["within"]})
      assert Enum.all?(entries, &is_list(&1["within"]))
      assert "gf:brandenburg" in within["bbbike:berlin"]
      assert "gf:germany" in within["bbbike:berlin"]
      assert "gf:us" in within["gf:us/california"]
      refute "gf:germany" in within["bbbike:aachen"]
      refute "gf:switzerland" in within["bbbike:basel"]
      refute "gf:serbia" in within["gf:kosovo"]

      # Regions split by the antimeridian frame their largest part, never the world.
      assert Enum.all?(entries, fn e ->
               is_nil(e["bbox"]) or Enum.at(e["bbox"], 2) - hd(e["bbox"]) <= 180
             end)
    else
      flunk("catalog.json not generated yet — run `mix atlas.gen_catalog`")
    end
  end

  @static Path.join(:code.priv_dir(:atlas), "static/regions")

  @tag :catalog_artifact
  test "committed globe outlines name catalog regions and land decodes" do
    names = @path |> File.read!() |> Jason.decode!() |> MapSet.new(& &1["name"])
    outlines = Path.join(@static, "outlines.json") |> File.read!() |> Jason.decode!()
    outline_names = Enum.map(outlines["features"], & &1["properties"]["name"])

    assert Enum.all?(outline_names, &MapSet.member?(names, &1))
    assert Enum.all?(~w(gf:germany bbbike:berlin gf:us gf:fiji), &(&1 in outline_names))

    land = Path.join(@static, "land.json") |> File.read!() |> Jason.decode!()
    assert land["type"] == "FeatureCollection"
    assert [%{"geometry" => %{"type" => type}} | _] = land["features"]
    assert type in ~w(Polygon MultiPolygon)
  end
end
