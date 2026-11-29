defmodule Atlas.Control.CatalogContainment do
  @moduledoc """
  Precompute, for each catalog entry, every region whose extract contains it
  (`"within"`), so the Setup wizard can absorb a region chosen inside another
  without loading any geometry at runtime.

  Geofabrik nests its extracts, so a Geofabrik entry lies inside its whole
  parent chain even where its own buffered outline pokes past the parent's.
  BBBike cities are rectangles placed under a country only for browsing; many
  cross a border, so for them only geometry counts.
  """
  alias Atlas.Control.Containment

  @doc ~s(Add a sorted `"within"` list and the outline's `"bbox"` to every entry.)
  def annotate(entries, shapes) do
    by_name = Map.new(entries, &{&1["name"], &1})
    shaped = Enum.filter(entries, &shapes[&1["name"]])

    Enum.map(entries, fn e ->
      base = nested(e, by_name) ++ geometric(e["name"], shaped, shapes)
      within = base ++ Enum.flat_map(base, &nested(by_name[&1], by_name))

      e
      |> Map.put("within", within |> Enum.uniq() |> Enum.sort())
      |> Map.put("bbox", bounds(shapes[e["name"]]))
    end)
  end

  @doc """
  Shapes keyed by entry name: Geofabrik geometry from `index-v1.json`, BBBike
  rectangles from each city's `.poly` file, fetched with `fetch_poly`.
  """
  def shapes(geofabrik_index, entries, fetch_poly) do
    geofabrik =
      for %{"properties" => %{"id" => id}, "geometry" => geometry} <-
            geofabrik_index["features"] || [],
          shape = Containment.from_geojson(geometry),
          into: %{},
          do: {"gf:" <> id, shape}

    entries
    |> Enum.filter(&(&1["source"] == "bbbike" and is_binary(&1["pbf_url"])))
    |> Task.async_stream(
      fn e ->
        {e["name"], fetch_poly.(String.replace_suffix(e["pbf_url"], ".osm.pbf", ".poly"))}
      end,
      max_concurrency: 4,
      timeout: 30_000,
      on_timeout: :kill_task
    )
    |> Enum.reduce(geofabrik, fn
      {:ok, {name, {:ok, text}}}, acc -> Map.put(acc, name, Containment.from_poly(text))
      _, acc -> acc
    end)
  end

  # Rounded to ~100 m; the map only needs a view to open on.
  defp bounds(nil), do: nil

  # A region split by the antimeridian (US, Russia, Fiji) would span the whole
  # world; frame its largest part instead.
  defp bounds(shape) do
    box =
      case Containment.bounds(shape) do
        [w, _, e, _] when e - w > 180 -> largest_part_bounds(shape)
        box -> box
      end

    box && Enum.map(box, &round_coord/1)
  end

  defp largest_part_bounds(shape) do
    shape
    |> Enum.map(&Containment.bounds([&1]))
    |> Enum.zip(shape)
    |> Enum.filter(fn {[w, _, e, _], _} -> e - w <= 180 end)
    |> Enum.max_by(fn {_, [outer | _]} -> ring_area(outer) end, fn -> {nil, nil} end)
    |> elem(0)
  end

  defp ring_area(ring) do
    ring
    |> Enum.zip(tl(ring) ++ [hd(ring)])
    |> Enum.reduce(0, fn {{x1, y1}, {x2, y2}}, acc -> acc + x1 * y2 - x2 * y1 end)
    |> abs()
  end

  defp round_coord(c) when is_integer(c), do: c
  defp round_coord(c), do: Float.round(c * 1.0, 3)

  defp geometric(name, shaped, shapes) do
    case shapes[name] do
      nil ->
        []

      shape ->
        for b <- shaped,
            b["name"] != name,
            Containment.contains?(shapes[b["name"]], shape),
            do: b["name"]
    end
  end

  defp nested(%{"source" => "geofabrik", "parent" => parent}, by_name),
    do: climb(parent, by_name, [])

  defp nested(_entry, _by_name), do: []

  defp climb(name, by_name, acc) do
    if is_nil(name) or name in acc or not Map.has_key?(by_name, name),
      do: acc,
      else: climb(by_name[name]["parent"], by_name, [name | acc])
  end
end
