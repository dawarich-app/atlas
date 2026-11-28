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
    else
      flunk("catalog.json not generated yet — run `mix atlas.gen_catalog`")
    end
  end
end
