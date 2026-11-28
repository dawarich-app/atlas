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

  defp climb(name, name, _by_name, _seen), do: true
  defp climb(nil, _ancestor, _by_name, _seen), do: false

  defp climb(name, ancestor, by_name, seen) do
    # `seen` stops a malformed catalog whose parents form a cycle.
    parent = by_name |> Map.get(name, %{}) |> Map.get(:parent)

    not MapSet.member?(seen, name) and
      climb(parent, ancestor, by_name, MapSet.put(seen, name))
  end
end
