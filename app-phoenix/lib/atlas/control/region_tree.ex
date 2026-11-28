defmodule Atlas.Control.RegionTree do
  @moduledoc """
  Containment between catalog regions. An entry's precomputed `within` list
  (see `Atlas.Control.CatalogContainment`) is authoritative; entries without
  one fall back to their `parent` chain.
  """

  @doc "True when `name` is `ancestor` or lies inside it."
  def within?(name, name, _catalog), do: true

  def within?(name, ancestor, catalog) do
    by_name = Map.new(catalog, &{&1.name, &1})

    case Map.get(by_name, name) do
      %{within: list} when is_list(list) -> ancestor in list
      _ -> climb(name, ancestor, by_name, MapSet.new())
    end
  end

  @doc """
  Toggle `name` in the picked list. Picking a region absorbs the picked regions
  inside it; a region inside a picked one is already covered and stays out.
  """
  def toggle(picked, name, catalog) do
    cond do
      name in picked -> List.delete(picked, name)
      Enum.any?(picked, &within?(name, &1, catalog)) -> picked
      true -> Enum.reject(picked, &within?(&1, name, catalog)) ++ [name]
    end
  end

  @doc "Drop picks missing from the catalog or inside another pick."
  def normalize(picked, catalog) do
    known = MapSet.new(catalog, & &1.name)

    picked
    |> Enum.filter(&MapSet.member?(known, &1))
    |> Enum.reduce([], &if(&1 in &2, do: &2, else: toggle(&2, &1, catalog)))
  end

  defp climb(name, name, _by_name, _seen), do: true
  defp climb(nil, _ancestor, _by_name, _seen), do: false

  defp climb(name, ancestor, by_name, seen) do
    # `seen` stops a malformed catalog whose parents form a cycle.
    parent = by_name |> Map.get(name, %{}) |> Map.get(:parent)

    not MapSet.member?(seen, name) and
      climb(parent, ancestor, by_name, MapSet.put(seen, name))
  end
end
