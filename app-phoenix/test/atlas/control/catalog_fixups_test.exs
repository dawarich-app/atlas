defmodule Atlas.Control.CatalogFixupsTest do
  use ExUnit.Case, async: true
  alias Atlas.Control.CatalogFixups

  defp entry(name, parent, kind, iso, label \\ nil),
    do: %{
      "name" => name,
      "parent" => parent,
      "kind" => kind,
      "iso" => iso,
      "label" => label || name
    }

  test "a Geofabrik region whose id path names a country moves under that country" do
    entries = [
      entry("gf:north-america", nil, "continent", []),
      entry("gf:us", "gf:north-america", "country", ["US"]),
      entry("gf:us/california", "gf:north-america", "subregion", ["US-CA"]),
      entry("gf:norcal", "gf:us/california", "subregion", []),
      entry("gf:us-west", "gf:north-america", "subregion", [])
    ]

    by = entries |> CatalogFixups.apply() |> Map.new(&{&1["name"], &1})
    assert by["gf:us/california"]["parent"] == "gf:us"
    # Already inside the country through California, and untouched without a code.
    assert by["gf:norcal"]["parent"] == "gf:us/california"
    assert by["gf:us-west"]["parent"] == "gf:north-america"
  end

  test "regions outside an id path keep their parent, whatever their ISO code" do
    entries = [
      entry("gf:europe", nil, "continent", []),
      entry("gf:serbia", "gf:europe", "country", ["RS"]),
      # Geofabrik ships Kosovo as its own extract; the Serbia one does not contain it.
      entry("gf:kosovo", "gf:europe", "subregion", ["RS-KM"]),
      entry("gf:germany", "gf:europe", "country", ["DE"]),
      entry("gf:bayern", "gf:germany", "subregion", ["DE-BY"]),
      entry("gf:atlantis/north", "gf:europe", "subregion", [])
    ]

    assert CatalogFixups.apply(entries) == entries
  end

  test "labels lose Geofabrik markup and path-style names" do
    labels =
      [
        entry("gf:us/district-of-columbia", nil, "subregion", [], "us/district-of-columbia"),
        entry("gf:us/new-york", nil, "subregion", [], "us/new-york"),
        entry("gf:us/us-virgin-islands", nil, "subregion", [], "us/us-virgin-islands"),
        entry(
          "gf:dolnoslaskie",
          nil,
          "subregion",
          [],
          "Województwo dolnośląskie<br />(Lower Silesian Voivodeship)"
        ),
        entry("gf:congo", nil, "country", [], "Congo (Republic/Brazzaville)")
      ]
      |> CatalogFixups.apply()
      |> Enum.map(& &1["label"])

    assert labels == [
             "District of Columbia",
             "New York",
             "US Virgin Islands",
             "Województwo dolnośląskie (Lower Silesian Voivodeship)",
             "Congo (Republic/Brazzaville)"
           ]
  end
end
