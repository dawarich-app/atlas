defmodule Mix.Tasks.Atlas.GenCatalog do
  @moduledoc """
  Regenerate `priv/regions/catalog.json` from the Geofabrik index and the
  BBBike city list. Build/CI-time only — never runs on user hardware.

      mix atlas.gen_catalog
      mix atlas.gen_catalog --out /tmp/catalog.json

  By default it fetches the Geofabrik index (with region outlines) + BBBike
  directory over HTTP, issues one HTTP HEAD per PBF URL for real sizes (HEAD
  failures leave the size null), and fetches each BBBike city's `.poly` so every
  entry's `within` list can be computed from the extract shapes. When the build host cannot reach an upstream (e.g. Geofabrik blocks the
  egress IP), feed locally-obtained index files instead:

      mix atlas.gen_catalog \\
        --geofabrik-file index-v1.json \\
        --bbbike-file bbbike-index.html \\
        --no-sizes --no-shapes

  Options:

    * `--out PATH`             — output file (default `priv/regions/catalog.json`)
    * `--geofabrik-file PATH`  — read the Geofabrik `index-v1.json` from disk instead of HTTP
                                 (the `-nogeom` index works too, without geometric `within`)
    * `--bbbike-file PATH`     — read the BBBike directory HTML from disk instead of HTTP
    * `--no-geofabrik`         — skip Geofabrik entirely; build a cities-only catalog
                                 from BBBike alone. Use when Geofabrik is unreachable.
    * `--no-sizes`             — skip the HEAD size probes (all `pbf_bytes` null; the
                                 UI falls back to coarse tier hints). Use for fully
                                 offline / egress-blocked generation.
    * `--no-shapes`            — skip the BBBike `.poly` fetches; cities then get no
                                 geometric `within` entries (nothing absorbs them).
    * `--outlines PATH`        — where to write the setup globe's region outlines
                                 (default `priv/static/regions/outlines.json`, or
                                 next to `--out` when that is given)
  """
  use Mix.Task
  alias Atlas.Control.{CatalogGenerator, RegionOutlines}

  @shortdoc "Regenerate priv/regions/catalog.json from Geofabrik + BBBike."
  @geofabrik_url "https://download.geofabrik.de/index-v1.json"
  @bbbike_index "https://download.bbbike.org/osm/bbbike/"

  @impl Mix.Task
  def run(args) do
    # Catalog generation needs HTTP and compiled modules, not the database or
    # control plane. A clean CI checkout has no services table to seed.
    Mix.Task.run("app.config")
    {:ok, _} = Application.ensure_all_started(:req)

    {opts, _, _} =
      OptionParser.parse(args,
        strict: [
          out: :string,
          geofabrik_file: :string,
          bbbike_file: :string,
          no_geofabrik: :boolean,
          no_sizes: :boolean,
          no_shapes: :boolean,
          outlines: :string
        ]
      )

    out = opts[:out] || Path.join(:code.priv_dir(:atlas), "regions/catalog.json")

    geofabrik =
      if opts[:no_geofabrik], do: %{"features" => []}, else: load_geofabrik(opts[:geofabrik_file])

    cities = load_bbbike(opts[:bbbike_file])

    Mix.shell().info(
      "Geofabrik features: #{length(geofabrik["features"])}; BBBike cities: #{length(cities)}"
    )

    head_fun = if opts[:no_sizes], do: fn _ -> {:error, :skipped} end, else: &head_size/1
    poly_fun = if opts[:no_shapes], do: fn _ -> {:error, :skipped} end, else: &get_poly/1
    {entries, shapes} = CatalogGenerator.build_all(geofabrik, cities, head_fun, poly_fun)
    nulls = Enum.count(entries, &is_nil(&1["pbf_bytes"]))

    case CatalogGenerator.write(entries, out) do
      :ok ->
        Mix.shell().info("Wrote #{length(entries)} entries (#{nulls} without size) -> #{out}")
        outlines = opts[:outlines] || outlines_path(opts[:out])
        :ok = shapes |> RegionOutlines.collection() |> RegionOutlines.write(outlines)
        Mix.shell().info("Wrote outlines for #{map_size(shapes)} regions -> #{outlines}")

      {:error, msg} ->
        Mix.raise("catalog invalid: #{msg}")
    end
  end

  # With --out the outlines go next to that catalog, so a scratch run never
  # overwrites the shipped file.
  defp outlines_path(nil), do: Path.join(:code.priv_dir(:atlas), "static/regions/outlines.json")
  defp outlines_path(out), do: Path.join(Path.dirname(out), "outlines.json")

  defp load_geofabrik(nil), do: Req.get!(@geofabrik_url).body
  defp load_geofabrik(path), do: path |> File.read!() |> Jason.decode!()

  defp load_bbbike(nil),
    do: @bbbike_index |> Req.get!() |> Map.fetch!(:body) |> parse_bbbike_index()

  defp load_bbbike(path), do: path |> File.read!() |> parse_bbbike_index()

  @doc "Extract `<City>` names from the BBBike directory index HTML."
  def parse_bbbike_index(html) do
    Regex.scan(~r/href="([^".\/][^"\/]*)\/"/, html)
    |> Enum.map(fn [_, name] -> name end)
    |> Enum.uniq()
  end

  defp get_poly(url) do
    case Req.get(url, retry: false) do
      {:ok, %{status: 200, body: body}} when is_binary(body) -> {:ok, body}
      _ -> {:error, :poly_failed}
    end
  end

  defp head_size(url) do
    case Req.head(url, retry: false) do
      {:ok, %{status: 200} = resp} ->
        case Req.Response.get_header(resp, "content-length") do
          [len | _] -> {:ok, String.to_integer(len)}
          _ -> {:error, :no_length}
        end

      _ ->
        {:error, :head_failed}
    end
  end
end
