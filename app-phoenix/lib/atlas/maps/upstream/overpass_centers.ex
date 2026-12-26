defmodule Atlas.Maps.Upstream.OverpassCenters do
  @moduledoc """
  Optional reuse of public relation centers within an Overpass data generation.
  A slot suggests IDs to omit from geometry work, never which objects to return.
  """

  alias Atlas.Maps.Upstream.Client

  @cache :overpass_centers
  @slots 256
  @max_ids 256
  @lifetime :timer.minutes(1)

  def fetch(req, opts, query) do
    source = req.options[:base_url]

    if System.get_env("OVERPASS_CENTER_CACHE") == "true" and is_binary(source) and
         opts[:osm_tags] in [nil, []] do
      # Hash coarse areas into fixed slots. Collisions can evict a hint, but
      # only exact IDs from the current query can reuse geometry.
      slot = :erlang.phash2({round(opts[:lat] * 100), round(opts[:lon] * 100)}, @slots)
      now = System.monotonic_time(:millisecond)

      case Cachex.get(@cache, slot) do
        {:ok, {^source, stamp, centers, expires}} when expires > now ->
          warm(req, query, slot, {stamp, centers, expires}, now)

        _ ->
          cold(req, query, slot)
      end
    else
      query.(req, [])
    end
  end

  defp cold(req, query, slot) do
    with {:ok, body} <- query.(req, []) do
      store(slot, req, body, System.monotonic_time(:millisecond) + @lifetime)
      {:ok, body}
    end
  end

  defp warm(req, query, slot, {stamp, centers, expires}, started) do
    ids = Map.keys(centers) |> Enum.sort()

    with {:ok, %{"elements" => elements} = body} when is_list(elements) <- query.(req, ids) do
      if generation(body) == stamp do
        restored = %{body | "elements" => restore(elements, centers)}
        store(slot, req, restored, expires)
        {:ok, restored}
      else
        refetch(req, query, slot, started)
      end
    end
  end

  # Never fill a response with geometry from another snapshot. A retry
  # shares the original receive budget and only runs on a generation change.
  defp refetch(req, query, slot, started) do
    Cachex.del(@cache, slot)
    elapsed = System.monotonic_time(:millisecond) - started
    remaining = min(req.options[:receive_timeout] || 25_000, 25_000) - elapsed

    if remaining > 0 do
      cold(Req.merge(req, receive_timeout: remaining), query, slot)
    else
      {:error, %Client.Unavailable{message: "overpass query deadline exceeded"}}
    end
  end

  defp generation(%{"osm3s" => %{"timestamp_osm_base" => stamp}}) when is_binary(stamp) do
    case DateTime.from_iso8601(stamp) do
      {:ok, _, 0} -> stamp
      _ -> nil
    end
  end

  defp generation(_), do: nil

  defp restore(elements, centers) do
    {prefix, relations} = Enum.split_while(elements, &(&1["type"] != "relation"))

    ordered =
      relations
      |> Enum.map(fn relation ->
        case Map.fetch(centers, relation["id"]) do
          {:ok, center} -> Map.put_new(relation, "center", center)
          :error -> relation
        end
      end)
      |> Enum.sort_by(& &1["id"])

    prefix ++ ordered
  end

  defp store(slot, req, %{"elements" => elements} = body, expires) when is_list(elements) do
    ttl = expires - System.monotonic_time(:millisecond)

    with stamp when is_binary(stamp) <- generation(body),
         true <- ttl > 0 do
      centers =
        for %{"type" => "relation", "id" => id, "center" => %{"lat" => lat, "lon" => lon}} <-
              elements,
            is_integer(id) and id > 0 and is_number(lat) and is_number(lon),
            into: %{},
            do: {id, %{"lat" => lat, "lon" => lon}}

      if map_size(centers) in 1..@max_ids do
        Cachex.put(@cache, slot, {req.options[:base_url], stamp, centers, expires}, expire: ttl)
      end
    end
  end

  defp store(_, _, _, _), do: :ok
end
