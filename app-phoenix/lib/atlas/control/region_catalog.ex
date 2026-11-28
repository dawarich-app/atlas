defmodule Atlas.Control.RegionCatalog do
  @moduledoc """
  Loads region presets from `priv/regions/*.env`.

  Each file is a simple `KEY=value` env file. Recognized keys:

    * `REGION_NAME` — short slug (defaults to filename without extension)
    * `REGION_LABEL` — human-readable label
    * `COUNTRY_CODE` — ISO 3166-1 alpha-2
    * `PBF_URL` / `PBF_URLS` — single URL or whitespace-separated list
    * `DEFAULT_LAT` / `DEFAULT_LON` / `DEFAULT_ZOOM` — initial map view

  Ported from `atlas/app/app/services/region_catalog.rb`.
  """

  defstruct [
    :name,
    :label,
    :country_code,
    :pbf_urls,
    :default_view,
    :kind,
    :parent,
    :pbf_bytes,
    :gtfs_url,
    :gtfs_name,
    :within,
    :bbox,
    iso: [],
    outline_keys: []
  ]

  @type t :: %__MODULE__{
          name: String.t(),
          label: String.t(),
          country_code: String.t() | nil,
          pbf_urls: [String.t()],
          default_view: %{lat: float() | nil, lon: float() | nil, zoom: integer() | nil},
          kind: String.t() | nil,
          parent: String.t() | nil,
          pbf_bytes: non_neg_integer() | nil,
          gtfs_url: String.t() | nil,
          gtfs_name: String.t() | nil,
          within: [String.t()] | nil,
          bbox: [number()] | nil,
          outline_keys: [String.t()],
          iso: [String.t()]
        }

  @doc """
  List all regions discovered in `priv/regions/`. Returns an empty list when
  the directory is missing. Results are sorted by name for deterministic order.
  """
  def all(dir \\ default_dir()) do
    curated =
      case File.ls(dir) do
        {:ok, files} ->
          files
          |> Enum.filter(&String.ends_with?(&1, ".env"))
          |> Enum.map(&load_file(Path.join(dir, &1)))

        {:error, _} ->
          []
      end

    baked = load_catalog(dir)
    baked_by_url = Map.new(baked, fn b -> {primary_url(b), b} end)

    # A curated preset that shares a PBF URL with a baked entry is the SAME
    # download — adopt the baked entry's hierarchy position (parent/kind) so the
    # preset nests correctly, keep the curated name (apply/transit config keys on
    # it), and drop the baked duplicate.
    # Outline keys name the baked extracts a region downloads, so the setup
    # globe finds them even after a curated preset renames the entry.
    enriched =
      Enum.map(curated, fn c ->
        keys = for url <- c.pbf_urls, b = baked_by_url[url], uniq: true, do: b.name
        %{enrich_from_baked(c, baked_by_url) | outline_keys: Enum.sort(keys)}
      end)

    baked = Enum.map(baked, &%{&1 | outline_keys: [&1.name]})

    curated_names = MapSet.new(curated, & &1.name)

    url_to_curated =
      curated
      |> Enum.map(&{primary_url(&1), &1.name})
      |> Enum.reject(&(elem(&1, 0) == nil))
      |> Map.new()

    # Baked entries superseded by a curated preset of a different name → rename
    # their references so children don't orphan when the baked entry is dropped.
    rename =
      for b <- baked,
          u = primary_url(b),
          not is_nil(u),
          cname = Map.get(url_to_curated, u),
          not is_nil(cname),
          cname != b.name,
          into: %{},
          do: {b.name, cname}

    baked_kept =
      Enum.reject(baked, fn b ->
        MapSet.member?(curated_names, b.name) or Map.has_key?(rename, b.name)
      end)

    (enriched ++ baked_kept)
    |> Enum.map(&reparent(&1, rename))
    |> inherit_country_codes()
    |> Enum.sort_by(& &1.name)
  end

  # Geofabrik publishes no country code below country level, so every subregion
  # and city arrives as nil even though its country is not in doubt — it is the
  # one its parent chain names. Anything consuming `country_code` (OTP's build
  # config picks a time zone from it) would otherwise see two thirds of the
  # catalog as unknown.
  defp inherit_country_codes(entries) do
    by_name = Map.new(entries, &{&1.name, &1})
    Enum.map(entries, &%{&1 | country_code: resolve_country_code(&1, by_name, MapSet.new())})
  end

  defp resolve_country_code(%__MODULE__{country_code: cc}, _by_name, _seen)
       when is_binary(cc) and cc != "",
       do: cc

  defp resolve_country_code(%__MODULE__{name: name, parent: parent}, by_name, seen) do
    # `seen` guards a malformed catalog whose parents form a cycle; without it
    # this recursion would never return.
    with false <- MapSet.member?(seen, name),
         %__MODULE__{} = up <- Map.get(by_name, parent) do
      resolve_country_code(up, by_name, MapSet.put(seen, name))
    else
      _ -> nil
    end
  end

  defp reparent(%__MODULE__{} = e, rename) do
    rename_one = &Map.get(rename, &1, &1)
    within = if is_list(e.within), do: e.within |> Enum.map(rename_one) |> Enum.uniq()
    %{e | parent: e.parent && rename_one.(e.parent), within: within}
  end

  defp primary_url(%__MODULE__{pbf_urls: [u]}), do: u
  defp primary_url(_), do: nil

  defp enrich_from_baked(%__MODULE__{pbf_urls: [_, _ | _] = urls} = curated, baked_by_url) do
    sizes =
      Enum.map(Enum.uniq(urls), fn url ->
        case baked_by_url[url] do
          %{pbf_bytes: bytes} when is_integer(bytes) -> bytes
          _ -> nil
        end
      end)

    boxes = Enum.map(Enum.uniq(urls), &(baked_by_url[&1] && baked_by_url[&1].bbox))

    %{
      curated
      | pbf_bytes: if(Enum.all?(sizes, &is_integer/1), do: Enum.sum(sizes), else: nil),
        bbox: union_bbox(boxes)
    }
  end

  defp enrich_from_baked(%__MODULE__{} = curated, baked_by_url) do
    case Map.get(baked_by_url, primary_url(curated)) do
      nil ->
        curated

      %__MODULE__{} = baked ->
        %{
          curated
          | parent: baked.parent,
            within: baked.within,
            bbox: baked.bbox,
            kind: curated.kind || baked.kind,
            country_code: curated.country_code || baked.country_code,
            pbf_bytes: curated.pbf_bytes || baked.pbf_bytes,
            iso: if(curated.iso in [nil, []], do: baked.iso, else: curated.iso)
        }
    end
  end

  # Only a complete union frames the whole preset; one spanning the antimeridian
  # would frame the world, so leave it out.
  defp union_bbox(boxes) do
    with true <- boxes != [] and Enum.all?(boxes, &is_list/1),
         [ws, ss, es, ns] = Enum.zip_with(boxes, & &1),
         box = [Enum.min(ws), Enum.min(ss), Enum.max(es), Enum.max(ns)],
         true <- Enum.at(box, 2) - hd(box) <= 180 do
      box
    else
      _ -> nil
    end
  end

  @doc "Find a region by name. Returns `nil` if not present."
  def find(name, dir \\ default_dir()) do
    Enum.find(all(dir), fn r -> r.name == name end)
  end

  @doc "Parentless entries (continents + curated presets), sorted by label."
  def roots(dir \\ default_dir()) do
    all(dir) |> Enum.filter(&is_nil(&1.parent)) |> Enum.sort_by(& &1.label)
  end

  @doc "Entries whose `parent` equals `name`, sorted by label."
  def children(name, dir \\ default_dir()) do
    all(dir) |> Enum.filter(&(&1.parent == name)) |> Enum.sort_by(& &1.label)
  end

  @doc """
  Build a parent-keyed index of the whole catalog in a single `all/1` read.

  Returns `%{parent_name => [%RegionCatalog{}, ...]}` where each entry is grouped
  under its `parent` field; roots (`parent: nil`) group under the `nil` key. Each
  child list is sorted by `label`, matching `roots/1`/`children/1` ordering.
  """
  def tree_index(dir \\ default_dir()) do
    dir |> all() |> index()
  end

  @doc "Build the tree index from an already loaded catalog."
  def index(regions) do
    regions
    |> Enum.group_by(& &1.parent)
    |> Map.new(fn {parent, entries} -> {parent, Enum.sort_by(entries, & &1.label)} end)
  end

  @doc "Case-insensitive match against label, name, and ISO codes."
  def search(query, dir \\ default_dir()) do
    q = String.downcase(String.trim(query))

    if q == "" do
      []
    else
      all(dir)
      |> Enum.filter(fn r ->
        haystack = [r.label, r.name | r.iso || []] |> Enum.join(" ") |> String.downcase()
        String.contains?(haystack, q)
      end)
      |> Enum.sort_by(& &1.label)
    end
  end

  @doc """
  Load `catalog.json` (the baked, generated catalog) from `dir`. Returns `[]`
  when the file is missing or malformed — the admin panel must never crash on a
  bad catalog.
  """
  def load_catalog(dir \\ default_dir()) do
    path = Path.join(dir, "catalog.json")

    with {:ok, body} <- File.read(path),
         {:ok, entries} when is_list(entries) <- Jason.decode(body) do
      Enum.map(entries, &from_catalog_entry/1)
    else
      _ -> []
    end
  end

  defp from_catalog_entry(e) do
    %__MODULE__{
      name: e["name"],
      label: e["label"] || e["name"],
      country_code: e["country_code"],
      pbf_urls: List.wrap(e["pbf_url"]),
      default_view: %{lat: nil, lon: nil, zoom: nil},
      kind: e["kind"],
      parent: e["parent"],
      within: e["within"],
      bbox: e["bbox"],
      pbf_bytes: e["pbf_bytes"],
      iso: e["iso"] || []
    }
  end

  @doc """
  Rough on-disk size hint for a region name, rendered next to region
  presets in the UI. Approximations only — values are derived from the
  Geofabrik PBF sizes as of early 2026.
  """
  def size_hint("planet"), do: "~1.1 TB"
  def size_hint("europe"), do: "~460 GB"
  def size_hint(name) when name in ~w(germany france italy), do: "~75 GB"

  def size_hint(name) when is_binary(name) do
    if String.contains?(name, "multi"), do: "~25 GB", else: "~15 GB"
  end

  def size_hint(_), do: "~15 GB"

  @doc """
  Human size for a region. Uses the real baked `pbf_bytes` when present;
  otherwise a coarse tier by `kind` (continent/country/subregion/city/planet),
  falling back to the name-based `size_hint/1` for curated presets without a
  kind.
  """
  def size_label(%__MODULE__{pbf_bytes: bytes}) when is_integer(bytes),
    do: format_bytes(bytes)

  def size_label(%__MODULE__{pbf_bytes: nil, pbf_urls: [_, _ | _]}), do: "Size not confirmed"

  def size_label(%__MODULE__{pbf_bytes: nil, kind: kind, name: name}),
    do: kind_size(kind) || size_hint(name)

  @doc "Identify different extracts without presenting a preset name as a coverage guarantee."
  def source_label(%{pbf_urls: urls}) when is_list(urls) do
    source =
      urls
      |> Enum.map(fn url ->
        case URI.parse(url).host do
          "download.geofabrik.de" -> "Geofabrik"
          "download.bbbike.org" -> "BBBike city extract"
          host -> host || "Custom extract"
        end
      end)
      |> Enum.uniq()
      |> Enum.join(" + ")

    source <> if(length(urls) > 1, do: " · #{length(urls)} extracts", else: "")
  end

  def source_label(_), do: "Source not specified"

  defp kind_size("planet"), do: "~1.1 TB"
  defp kind_size("continent"), do: "~460 GB"
  defp kind_size("country"), do: "~75 GB"
  defp kind_size("subregion"), do: "~25 GB"
  defp kind_size("city"), do: "~15 GB"
  defp kind_size(_), do: nil

  @doc """
  Decimal (base-1000) byte formatter — TB/GB/MB/KB. This is the shared
  convention for byte counts sourced from Geofabrik downloads (region PBF
  sizes here, download progress in `AtlasWeb.Settings.RegionTab`): Geofabrik
  itself advertises file sizes in decimal GB, so a binary/1024-based
  formatter would render a different, incorrect number under the same "GB"
  label. Public so other modules format bytes the same way rather than
  growing their own (in)compatible copy.
  """
  def format_bytes(b) when b >= 1_000_000_000_000, do: "#{round1(b / 1_000_000_000_000)} TB"
  def format_bytes(b) when b >= 1_000_000_000, do: "#{round1(b / 1_000_000_000)} GB"
  def format_bytes(b) when b >= 1_000_000, do: "#{round1(b / 1_000_000)} MB"
  def format_bytes(b), do: "#{round1(b / 1_000)} KB"

  defp round1(f), do: :erlang.float_to_binary(Float.round(f * 1.0, 1), decimals: 1)

  defp default_dir do
    Application.app_dir(:atlas, "priv/regions")
  end

  defp load_file(path) do
    env = parse_env(File.read!(path))
    fallback_name = Path.basename(path, ".env")

    %__MODULE__{
      name: env["REGION_NAME"] || fallback_name,
      label: env["REGION_LABEL"] || fallback_name,
      country_code: env["COUNTRY_CODE"],
      pbf_urls: extract_pbf_urls(env),
      default_view: extract_view(env),
      gtfs_url: presence(env["GTFS_URL"]),
      gtfs_name: presence(env["GTFS_NAME"]),
      iso: []
    }
  end

  defp extract_pbf_urls(env) do
    cond do
      is_binary(env["PBF_URLS"]) and String.trim(env["PBF_URLS"]) != "" ->
        env["PBF_URLS"] |> String.split(~r/\s+/, trim: true)

      is_binary(env["PBF_URL"]) ->
        [env["PBF_URL"]]

      true ->
        []
    end
  end

  defp extract_view(env) do
    %{
      lat: parse_float(env["DEFAULT_LAT"]),
      lon: parse_float(env["DEFAULT_LON"]),
      zoom: parse_int(env["DEFAULT_ZOOM"])
    }
  end

  defp parse_env(content) do
    content
    |> String.split("\n", trim: true)
    |> Enum.reduce(%{}, fn line, acc ->
      line = String.trim(line)

      cond do
        line == "" -> acc
        String.starts_with?(line, "#") -> acc
        true -> parse_line(line, acc)
      end
    end)
  end

  defp parse_line(line, acc) do
    case Regex.run(~r/\A([A-Z_][A-Z0-9_]*)=(.*)\z/, line) do
      [_, key, raw_value] -> Map.put(acc, key, unquote_value(raw_value))
      _ -> acc
    end
  end

  defp unquote_value(value) do
    if String.starts_with?(value, "\"") and String.ends_with?(value, "\"") do
      String.slice(value, 1..-2//1)
    else
      value
    end
  end

  defp presence(nil), do: nil

  defp presence(s) when is_binary(s) do
    case String.trim(s) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp parse_float(nil), do: nil

  defp parse_float(s) when is_binary(s) do
    case Float.parse(s) do
      {f, _} -> f
      :error -> nil
    end
  end

  defp parse_int(nil), do: nil

  defp parse_int(s) when is_binary(s) do
    case Integer.parse(s) do
      {n, _} -> n
      :error -> nil
    end
  end
end
