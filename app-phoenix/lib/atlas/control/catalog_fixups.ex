defmodule Atlas.Control.CatalogFixups do
  @moduledoc """
  Corrections to upstream catalog entries that the Setup wizard relies on.

  Geofabrik hangs the US states (`us/california`) under North America rather
  than the United States, so a country would not contain its own states. Its
  index also names them `us/california` and embeds `<br />` in some labels.
  """
  alias Atlas.Control.RegionTree

  @doc "Fix parents and labels of catalog entries (string-keyed maps)."
  def apply(entries) do
    tree = Enum.map(entries, &%{name: &1["name"], parent: &1["parent"]})
    names = MapSet.new(entries, & &1["name"])

    Enum.map(entries, fn e ->
      e
      |> Map.update!("label", &clean_label/1)
      |> move_into_path_parent(names, tree)
    end)
  end

  # `gf:us/california` lies inside `gf:us`: Geofabrik nests the extract in the
  # path. ISO 3166-2 codes are not used here; they follow claims, not extracts
  # (Kosovo is coded RS-KM but ships separately from Serbia).
  defp move_into_path_parent(%{"name" => "gf:" <> id} = e, names, tree) do
    with [prefix, _] <- String.split(id, "/", parts: 2),
         container = "gf:" <> prefix,
         true <- MapSet.member?(names, container),
         false <- RegionTree.within?(e["name"], container, tree) do
      Map.put(e, "parent", container)
    else
      _ -> e
    end
  end

  defp move_into_path_parent(e, _names, _tree), do: e

  defp clean_label(label) do
    if label =~ ~r{^[a-z]+/[a-z-]+$} do
      label
      |> String.split("/")
      |> List.last()
      |> String.split("-")
      |> Enum.map_join(" ", &word/1)
    else
      label |> String.replace(~r{\s*<br\s*/?>\s*}, " ") |> String.trim()
    end
  end

  defp word("us"), do: "US"
  defp word(w) when w in ~w(of and the), do: w
  defp word(w), do: String.capitalize(w)
end
