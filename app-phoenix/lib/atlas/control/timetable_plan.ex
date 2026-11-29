defmodule Atlas.Control.TimetablePlan do
  @moduledoc "Which timetable each region chosen in the setup wizard gets."
  alias Atlas.Control.{RegionTree, TransitSources}

  @doc """
  Timetable status per selected region when transit is chosen: a connected
  source, one the user turned off, a catalog provider that install will
  connect, or nothing.
  """
  def for_draft(draft, catalog) do
    if "transit" in draft["capabilities"] do
      providers = TransitSources.catalog()
      by_id = Map.new(providers, &{&1["id"], &1})
      sources = Enum.map(TransitSources.all(), &with_catalog_regions(&1, by_id))
      known = MapSet.new(sources, & &1["id"])
      # A provider the user already has (even turned off) is theirs to manage, not ours to offer.
      offered = Enum.reject(providers, &MapSet.member?(known, &1["id"]))

      for name <- draft["regions"], region = Enum.find(catalog, &(&1.name == name)) do
        {region, timetable_for(name, sources, offered, catalog)}
      end
    else
      []
    end
  end

  # A connected catalog provider takes its regions from the current catalog, so
  # a source saved before a region was renamed still matches. A source whose
  # feed the user swapped is no longer that provider.
  defp with_catalog_regions(source, by_id) do
    provider = by_id[source["id"]]
    feeds = ~w(url realtime_url)

    if provider && Map.take(provider, feeds) == Map.take(source, feeds),
      do: Map.put(source, "regions", provider["regions"]),
      else: source
  end

  @doc "True when `source` covers the whole region `name`, not just places inside it."
  def covers_all?(source, name, catalog),
    do: Enum.any?(source["regions"] || [], &RegionTree.within?(name, &1, catalog))

  defp timetable_for(name, sources, offered, catalog) do
    # A source counts for a region it covers or one that contains its area.
    covers? = fn source ->
      covers_all?(source, name, catalog) or
        Enum.any?(source["regions"] || [], &RegionTree.within?(&1, name, catalog))
    end

    {enabled, off} = Enum.split_with(sources, & &1["enabled"])

    cond do
      source = Enum.find(enabled, covers?) -> {:configured, source}
      source = Enum.find(off, covers?) -> {:off, source}
      provider = Enum.find(offered, covers?) -> {:catalog, provider}
      true -> :missing
    end
  end
end
