defmodule Atlas.Maps.Reverse do
  @moduledoc """
  Reverse geocoding orchestrator. Mirrors Rails `ReverseOrchestrator` (single lookup)
  and `BatchReverseGeocoder` (batch).

  ## Batch contract

  Each grid cell holds one result per language. Only an exact match on the
  original query coordinates and language is a cache hit. Nearby points can
  resolve to different addresses even when they round to the same cell.

  Within one batch, exact repeats share a lookup. Successful reuse counts
  as a hit. A shared lookup failure counts against each affected input.

  Input:

      %{
        coords: [%{lat: 52.5, lon: 13.4, id: "p1"}, ...],
        lang: "en" | nil
      }

  Output:

      {:ok, %{
        results: [
          %{id: "p1", coord: %{lat: 52.5, lon: 13.4}, here: <feature>, admin: <admin>},
          ...
        ],
        cache_hits: non_neg_integer,
        cache_misses: non_neg_integer,
        upstream_errors: non_neg_integer
      }}

  Or, on per-item failure, the result item is:

      %{id: "p1", coord: %{raw_lat: "abc", raw_lon: nil}, error: "lat must be numeric"}

  Over the cap (`@max_coords = 500`):

      {:error, :too_many, 500}
  """
  require Logger
  alias Atlas.Maps.{Place, Result, Upstream.Client, Upstream.Photon, Upstream.Placeholder}

  @max_coords 500
  @grid_decimals 4
  @cache_version "v2"
  # 30 days
  @cache_ttl :timer.hours(720)

  def max_coords, do: @max_coords
  def grid_decimals, do: @grid_decimals

  def lookup(opts) do
    %{lat: lat, lon: lon} = Map.new(opts)
    lang = opts[:lang]

    case Photon.reverse(lat: lat, lon: lon, lang: lang) do
      {:ok, geojson} ->
        feature = normalize_feature(geojson)
        admin = if feature, do: maybe_enrich_admin(feature, lang), else: %{}
        {:ok, %Result{features: %{here: feature, admin: admin}, upstream_status: "ok"}}

      {:error, %Client.Unavailable{} = e} ->
        Logger.warning("photon unavailable: #{Exception.message(e)}")
        {:error, e}

      {:error, %Client.BadResponse{} = e} ->
        Logger.warning("photon bad response: #{Exception.message(e)}")
        {:error, e}
    end
  end

  defp normalize_feature(%{"features" => [feature | _]}), do: Place.from_photon_feature(feature)
  defp normalize_feature(_), do: nil

  defp maybe_enrich_admin(%{admin: admin} = feature, lang) do
    if Map.get(admin, :city) && Map.get(admin, :country) do
      admin
    else
      case Placeholder.admin_for(text: to_string(feature.name), lang: lang) do
        nil -> admin
        placeholder_admin -> Map.merge(placeholder_admin, admin)
      end
    end
  end

  @doc """
  Batch reverse geocode up to `@max_coords` entries.

  Returns `{:ok, summary}` on success (even when individual items fail — those
  produce per-item error entries). Returns `{:error, :too_many, max}` when the
  input exceeds the cap.
  """
  def batch(%{coords: coords} = opts) when is_list(coords) do
    lang = opts[:lang]

    if length(coords) > @max_coords do
      {:error, :too_many, @max_coords}
    else
      do_batch(coords, lang)
    end
  end

  defp do_batch(coords, lang) do
    inputs = Enum.map(coords, &parse_coord/1)
    points = for {:point, point, _raw} <- inputs, uniq: true, do: point

    tasks =
      Task.async_stream(
        points,
        fn {lat, lon} -> do_lookup_with_cache(lat, lon, lang) end,
        max_concurrency: 16,
        ordered: true,
        timeout: 5_000,
        on_timeout: :kill_task
      )

    lookups = Map.new(Enum.zip(points, tasks))
    {items, _} = Enum.map_reduce(inputs, lookups, &restore_item/2)
    counts = Enum.frequencies_by(items, &elem(&1, 0))
    hits = Map.get(counts, :hit, 0)
    successful_misses = Map.get(counts, :miss_ok, 0)

    {:ok,
     %{
       results: Enum.map(items, &elem(&1, 1)),
       cache_hits: hits,
       cache_misses: successful_misses + Map.get(counts, :miss_error, 0),
       upstream_errors: length(items) - hits - successful_misses
     }}
  end

  defp parse_coord(coord) do
    {raw_lat, raw_lon, id} = raw = raw_fields(coord)

    with {:ok, lat} <- coerce_float(raw_lat, "lat"),
         {:ok, lon} <- coerce_float(raw_lon, "lon") do
      {:point, {lat, lon}, raw}
    else
      {:error, msg} ->
        {:bad_input, %{id: id, coord: %{raw_lat: raw_lat, raw_lon: raw_lon}, error: msg}}
    end
  end

  defp restore_item({:bad_input, _} = error, lookups), do: {error, lookups}

  defp restore_item({:point, point, {raw_lat, raw_lon, id}}, lookups) do
    # The first successful miss fills the batch-local cache. Failures stay
    # failures for every affected input and are never promoted to hits.
    Map.get_and_update!(lookups, point, fn
      {:ok, {:miss_ok, item}} ->
        {{:miss_ok, Map.put(item, :id, id)}, {:ok, {:hit, item}}}

      {:ok, {status, item}} = result ->
        {{status, Map.put(item, :id, id)}, result}

      {:exit, _} = exit ->
        item = %{id: id, coord: %{lat: raw_lat, lon: raw_lon}, here: nil, admin: %{}}
        {{:timeout, item}, exit}
    end)
  end

  defp raw_fields(coord) when is_map(coord) do
    {Map.get(coord, "lat") || Map.get(coord, :lat), Map.get(coord, "lon") || Map.get(coord, :lon),
     Map.get(coord, "id") || Map.get(coord, :id)}
  end

  defp coerce_float(nil, name), do: {:error, "#{name} must be numeric"}
  defp coerce_float(v, _) when is_number(v), do: {:ok, v * 1.0}

  defp coerce_float(v, name) when is_binary(v) do
    case Float.parse(v) do
      {f, ""} -> {:ok, f}
      {f, _} -> {:ok, f}
      :error -> {:error, "#{name} must be numeric"}
    end
  end

  defp coerce_float(_, name), do: {:error, "#{name} must be numeric"}

  defp do_lookup_with_cache(lat, lon, lang) do
    {key, fingerprint} = cache_identity(lat, lon, lang)

    case Cachex.get(:reverse_cache, key) do
      {:ok, %{fingerprint: ^fingerprint, here: here, admin: admin}} ->
        {:hit, %{coord: %{lat: lat, lon: lon}, here: here, admin: admin}}

      _ ->
        perform_lookup_and_cache({key, fingerprint}, lat, lon, lang)
    end
  end

  defp perform_lookup_and_cache({key, fingerprint}, lat, lon, lang) do
    case lookup(lat: lat, lon: lon, lang: lang) do
      {:ok, %Result{features: %{here: here, admin: admin}, upstream_status: "ok"}} ->
        entry = %{fingerprint: fingerprint, here: here, admin: admin}
        Cachex.put(:reverse_cache, key, entry, expire: @cache_ttl)
        {:miss_ok, %{coord: %{lat: lat, lon: lon}, here: here, admin: admin}}

      _ ->
        {:miss_error, %{coord: %{lat: lat, lon: lon}, here: nil, admin: %{}}}
    end
  end

  # Bound the cache to one entry per cell and language, but never reuse a
  # neighbor's result. Keep the input coordinates out of both identifiers.
  defp cache_identity(lat, lon, lang) do
    secret = Application.fetch_env!(:atlas, :reverse_cache_secret)
    cell = {Float.round(lat, @grid_decimals), Float.round(lon, @grid_decimals), lang}
    key = "rg:#{@cache_version}:" <> fingerprint(secret, cell)
    {key, fingerprint(secret, {lat, lon, lang})}
  end

  defp fingerprint(secret, value) do
    :crypto.mac(:hmac, :sha256, secret, :erlang.term_to_binary(value))
  end
end
