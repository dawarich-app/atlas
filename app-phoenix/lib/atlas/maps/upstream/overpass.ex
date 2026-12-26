defmodule Atlas.Maps.Upstream.Overpass do
  @moduledoc """
  Overpass API client.

  Builds Overpass QL for the two shapes the app needs — `around/2` (radius) and
  `bbox/2` (bounding box) — from a list of OSM tag selectors.
  """

  alias Atlas.Maps.Upstream.{Client, OverpassCenters}

  def default do
    Client.build_from_env("OVERPASS", "http://localhost:8002",
      timeout: 25_000,
      open_timeout: 2_000
    )
  end

  def around(req \\ default(), opts) do
    OverpassCenters.fetch(req, opts, fn client, ids ->
      run_around(client, build_query(opts, ids))
    end)
  end

  defp run_around(req, ql) do
    # Overpass can time out after emitting the nodes and still return HTTP 200.
    case Client.post_raw(req, "/api/interpreter", ql) do
      {:ok, %{"remark" => "runtime error:" <> _}} ->
        {:error, %Client.Unavailable{message: "overpass query failed"}}

      result ->
        result
    end
  end

  def bbox(req \\ default(), opts) do
    ql = build_bbox_query(opts)
    Client.post_raw(req, "/api/interpreter", ql)
  end

  defp build_bbox_query(opts) do
    # Rails bbox contract: [s, w, n, e]. Overpass needs s,w,n,e clause too.
    [s, w, n, e] = opts[:bbox]
    filters = opts[:filters] || []
    limit = opts[:limit] || 300
    timeout = opts[:timeout] || 25

    bbox_clause = "#{s},#{w},#{n},#{e}"

    statements =
      cond do
        filters == [] ->
          ~s|node(#{bbox_clause});way(#{bbox_clause});relation(#{bbox_clause});|

        opts[:relations] ->
          Enum.map_join(filters, "", &discovery_selector(&1, bbox_clause))

        true ->
          poi_selectors(filters, bbox_clause)
      end

    ~s|[out:json][timeout:#{timeout}];(#{statements});out body center #{limit};|
  end

  defp discovery_selector(selector, bbox_clause) do
    [key, value] = String.split(selector, "=", parts: 2)
    Enum.map_join(~w(node way relation), "", &~s|#{&1}["#{key}"="#{value}"](#{bbox_clause});|)
  end

  defp poi_selectors(filters, bbox) do
    filters
    |> Enum.uniq()
    |> Enum.map(&String.split(&1, "=", parts: 2))
    |> Enum.group_by(fn [key, _] -> key end, fn [_, value] -> value end)
    |> Enum.map_join("", fn {key, values} ->
      for filter <- tag_filters(key, values), kind <- ~w(node way), into: "" do
        "#{kind}#{filter}(#{bbox});"
      end
    end)
  end

  # Only interpolate catalog values that are literal in Overpass regexes.
  defp tag_filters(key, values) do
    if length(values) > 1 and Enum.all?(values, &Regex.match?(~r/\A[a-zA-Z0-9_:]+\z/, &1)) do
      [~s/["#{key}"~"^(#{Enum.join(values, "|")})$"]/]
    else
      Enum.map(values, &~s/["#{key}"="#{&1}"]/)
    end
  end

  defp build_query(opts, ids) do
    %{lat: lat, lon: lon, radius: r} = Map.new(opts)
    tags = opts[:osm_tags] || []
    timeout = opts[:timeout] || 25

    around_clause = "around:#{r},#{lat},#{lon}"

    header = "[out:json][timeout:#{timeout}];"

    case tags do
      [] ->
        # A nearby relation has a nearby direct node or way member. Reuse
        # those sets instead of repeating the geometry tests on all members.
        # Keep node coordinates, but skip unused way and relation member lists.
        header <>
          "node(#{around_clause})->.n;way(#{around_clause})->.w;.n out body;" <>
          relation_query(ids)

      tags ->
        statements =
          Enum.map_join(tags, "", fn tag ->
            [k, v] = String.split(tag, ":", parts: 2)
            ~s|node["#{k}"="#{v}"](#{around_clause});way["#{k}"="#{v}"](#{around_clause});|
          end)

        header <> "(#{statements});out body center;"
    end
  end

  defp relation_query([]), do: "(.w;rel(bn.n);rel(bw.w););out tags center;"

  defp relation_query(ids) do
    # Intersect with this query's relations before selecting tag-only output.
    ".w out tags center;(rel(bn.n);rel(bw.w);)->.r;" <>
      "rel.r(id:#{Enum.join(ids, ",")})->.cached;(.r; - .cached;);out tags center;.cached out tags;"
  end
end
