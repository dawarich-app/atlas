defmodule Atlas.Control.Containment do
  @moduledoc """
  Whether one region's extract shape lies inside another's. Used when the
  region catalog is generated, never at runtime.

  A shape is a multipolygon: a list of polygons, each a list of rings
  (`[outer | holes]`), each ring a list of `{lon, lat}` points.

  The test is strict on purpose. Absorbing a region that is not really inside
  loses data across the border; failing to absorb only downloads twice.
  """

  @doc "True when every part of `inner` lies inside `outer`."
  def contains?(outer, inner) do
    inner_rings = Enum.map(inner, &hd/1)
    holes = Enum.flat_map(outer, &tl/1)

    bbox_within?(bbox(outer), bbox(inner)) and
      Enum.all?(inner_rings, fn ring -> Enum.all?(ring, &inside?(outer, &1)) end) and
      not crosses?(Enum.flat_map(inner_rings, &edges/1), Enum.flat_map(outer, &rings_edges/1)) and
      not Enum.any?(holes, fn hole -> Enum.any?(hole, &inside?(inner, &1)) end)
  end

  @doc "Parse a GeoJSON Polygon or MultiPolygon geometry."
  def from_geojson(%{"type" => "Polygon", "coordinates" => rings}), do: [polygon(rings)]

  def from_geojson(%{"type" => "MultiPolygon", "coordinates" => polys}),
    do: Enum.map(polys, &polygon/1)

  def from_geojson(_), do: nil

  @doc "Parse an Osmosis `.poly` file (sections named `!…` are holes)."
  def from_poly(text) do
    text
    |> String.split("\n", trim: true)
    |> Enum.map(&String.trim/1)
    |> tl()
    |> Enum.chunk_by(&(&1 == "END"))
    |> Enum.reject(&(&1 == ["END"] or &1 == ["END", "END"]))
    |> Enum.map(fn [name | points] ->
      {String.starts_with?(name, "!"), Enum.map(points, &point/1)}
    end)
    |> Enum.reduce([], fn
      {true, ring}, [[outer | holes] | rest] -> [[outer | holes ++ [ring]] | rest]
      {false, ring}, acc -> [[ring] | acc]
    end)
    |> Enum.reverse()
  end

  defp polygon(rings),
    do: Enum.map(rings, fn ring -> Enum.map(ring, fn [x, y | _] -> {x, y} end) end)

  defp point(line) do
    [x, y] = line |> String.split() |> Enum.map(&number/1)
    {x, y}
  end

  defp number(s) do
    {n, _} = Float.parse(s)
    n
  end

  defp inside?(shape, pt) do
    Enum.any?(shape, fn [outer | holes] ->
      in_ring?(outer, pt) and not Enum.any?(holes, &in_ring?(&1, pt))
    end)
  end

  # Ray casting.
  defp in_ring?(ring, {x, y}) do
    ring
    |> edges()
    |> Enum.count(fn {{x1, y1}, {x2, y2}} ->
      y1 > y != y2 > y and x < (x2 - x1) * (y - y1) / (y2 - y1) + x1
    end)
    |> rem(2) == 1
  end

  defp rings_edges(polygon), do: Enum.flat_map(polygon, &edges/1)

  defp edges([first | _] = ring), do: Enum.zip(ring, tl(ring) ++ [first])

  defp crosses?(a_edges, b_edges) do
    Enum.any?(a_edges, fn a ->
      box = seg_bbox(a)
      Enum.any?(b_edges, &(boxes_overlap?(box, seg_bbox(&1)) and proper_cross?(a, &1)))
    end)
  end

  # Strict crossing: the segments' endpoints lie on opposite sides of each
  # other. Touching or collinear edges (shared borders) do not count.
  defp proper_cross?({p1, p2}, {q1, q2}) do
    orient(p1, p2, q1) * orient(p1, p2, q2) < 0 and orient(q1, q2, p1) * orient(q1, q2, p2) < 0
  end

  defp orient({ax, ay}, {bx, by}, {cx, cy}) do
    v = (bx - ax) * (cy - ay) - (by - ay) * (cx - ax)

    cond do
      v > 0 -> 1
      v < 0 -> -1
      true -> 0
    end
  end

  @doc "Outer bounds of a shape as `[west, south, east, north]`."
  def bounds(shape) do
    {w, s, e, n} = bbox(shape)
    [w, s, e, n]
  end

  defp bbox(shape) do
    {xs, ys} = shape |> Enum.flat_map(&hd/1) |> Enum.unzip()
    {Enum.min(xs), Enum.min(ys), Enum.max(xs), Enum.max(ys)}
  end

  defp seg_bbox({{x1, y1}, {x2, y2}}), do: {min(x1, x2), min(y1, y2), max(x1, x2), max(y1, y2)}

  defp bbox_within?({ox0, oy0, ox1, oy1}, {ix0, iy0, ix1, iy1}),
    do: ix0 >= ox0 and iy0 >= oy0 and ix1 <= ox1 and iy1 <= oy1

  defp boxes_overlap?({ax0, ay0, ax1, ay1}, {bx0, by0, bx1, by1}),
    do: ax0 <= bx1 and bx0 <= ax1 and ay0 <= by1 and by0 <= ay1
end
