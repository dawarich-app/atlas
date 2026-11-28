defmodule Atlas.Control.RegionOutlines do
  @moduledoc """
  Simplified region outlines for the setup wizard's globe, written as one
  GeoJSON FeatureCollection when the catalog is generated.

  Rings are wound the way d3-geo expects (exterior clockwise, holes
  counter-clockwise in lon/lat); d3 treats polygons on the sphere, and a ring
  wound the other way draws as the whole Earth minus the region.
  """

  @doc "Outline features for `shapes` (`%{name => Containment shape}`), simplified to `tolerance` degrees."
  def collection(shapes, tolerance \\ 0.02) do
    features =
      for {name, shape} <- Enum.sort(shapes),
          polygons = Enum.flat_map(shape, &polygon(&1, tolerance)),
          polygons != [] do
        %{
          "type" => "Feature",
          "properties" => %{"name" => name},
          "geometry" => %{"type" => "MultiPolygon", "coordinates" => polygons}
        }
      end

    %{"type" => "FeatureCollection", "features" => features}
  end

  @doc "Write `collection` as compact JSON, creating the directory."
  def write(collection, path) do
    File.mkdir_p!(Path.dirname(path))
    File.write!(path, Jason.encode!(collection))
  end

  defp polygon([outer | holes], tolerance) do
    case ring(outer, tolerance, :clockwise) do
      nil -> []
      outer -> [[outer | for(hole <- holes, r = ring(hole, tolerance, :counter), do: r)]]
    end
  end

  # Douglas–Peucker on a closed ring collapses it to two points, so open it at
  # its first point and split at the point farthest from it.
  defp ring(points, tolerance, winding) do
    open = points |> Enum.map(&round_point/1) |> drop_closing()

    with true <- length(open) >= 3,
         far = farthest(open),
         simplified = simplify(Enum.take(open, far + 1), tolerance),
         rest = simplify(Enum.drop(open, far) ++ [hd(open)], tolerance),
         closed = Enum.drop(simplified, -1) ++ rest,
         true <- length(Enum.uniq(closed)) >= 3 do
      wind(closed, winding)
    else
      _ -> nil
    end
  end

  defp round_point({x, y}), do: [Float.round(x * 1.0, 3), Float.round(y * 1.0, 3)]

  defp drop_closing(points) do
    if length(points) > 1 and hd(points) == List.last(points),
      do: Enum.drop(points, -1),
      else: points
  end

  defp farthest([[x0, y0] | _] = points) do
    points
    |> Enum.with_index()
    |> Enum.max_by(fn {[x, y], _} -> (x - x0) ** 2 + (y - y0) ** 2 end)
    |> elem(1)
  end

  defp simplify(points, _tolerance) when length(points) < 3, do: points

  defp simplify(points, tolerance) do
    first = hd(points)
    last = List.last(points)
    inner = points |> Enum.slice(1..-2//1) |> Enum.with_index(1)
    {point, index} = Enum.max_by(inner, fn {p, _} -> distance(p, first, last) end)

    if distance(point, first, last) > tolerance do
      Enum.drop(simplify(Enum.take(points, index + 1), tolerance), -1) ++
        simplify(Enum.drop(points, index), tolerance)
    else
      [first, last]
    end
  end

  defp distance([x, y], [x1, y1], [x2, y2]) do
    {dx, dy} = {x2 - x1, y2 - y1}
    length = :math.sqrt(dx * dx + dy * dy)

    if length == 0,
      do: :math.sqrt((x - x1) ** 2 + (y - y1) ** 2),
      else: abs(dy * x - dx * y + x2 * y1 - y2 * x1) / length
  end

  defp wind(ring, winding) do
    clockwise? = signed_area(ring) < 0
    ring = if clockwise? == (winding == :clockwise), do: ring, else: Enum.reverse(ring)
    if hd(ring) == List.last(ring), do: ring, else: ring ++ [hd(ring)]
  end

  defp signed_area(ring) do
    ring
    |> Enum.zip(tl(ring) ++ [hd(ring)])
    |> Enum.reduce(0, fn {[x1, y1], [x2, y2]}, acc -> acc + x1 * y2 - x2 * y1 end)
  end
end
