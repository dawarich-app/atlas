defmodule Atlas.Maps.Upstream.OverpassCentersTest do
  use ExUnit.Case, async: false

  alias Atlas.Maps.Upstream.{Client, Overpass}

  @point [lat: 52.52, lon: 13.405, radius: 200]
  @base "2026-12-26T10:00:00Z"
  @next "2026-12-26T11:00:00Z"
  @center %{"lat" => 52.521, "lon" => 13.41}
  @first %{"type" => "relation", "id" => 11, "center" => @center}
  @second %{"type" => "relation", "id" => 22, "center" => %{"lat" => 52, "lon" => 13}}

  setup do
    Cachex.clear(:overpass_centers)
    original = System.get_env("OVERPASS_CENTER_CACHE")
    System.put_env("OVERPASS_CENTER_CACHE", "true")

    on_exit(fn ->
      Cachex.clear(:overpass_centers)

      if original,
        do: System.put_env("OVERPASS_CENTER_CACHE", original),
        else: System.delete_env("OVERPASS_CENTER_CACHE")
    end)

    %{source: source()}
  end

  defp source do
    bypass = Bypass.open()
    {bypass, Client.build("http://localhost:#{bypass.port}")}
  end

  defp request({bypass, req}, replies, opts \\ @point) do
    parent = self()
    seq = :atomics.new(1, [])

    Bypass.stub(bypass, "POST", "/api/interpreter", fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(parent, {:query, body})
      i = :atomics.add_get(seq, 1, 1)
      Plug.Conn.resp(conn, 200, Jason.encode!(Enum.at(replies, i - 1, %{})))
    end)

    result = Overpass.around(req, opts)
    assert :atomics.get(seq, 1) == length(replies)

    result
  end

  defp data(stamp, elements),
    do: %{"osm3s" => %{"timestamp_osm_base" => stamp}, "elements" => elements}

  defp cold(source) do
    body = data(@base, [@first])
    assert {:ok, ^body} = request(source, [body])
    assert_received {:query, q}
    refute q =~ "rel.r(id:"
  end

  test "one query per request retains live tags and restores ID order across nearby points", %{
    source: s
  } do
    cold(s)
    way = %{"type" => "way", "id" => 11, "center" => %{"lat" => 1, "lon" => 2}}
    changed = %{"type" => "relation", "id" => 11, "tags" => %{"name" => "A"}}
    body = data(@base, [way, @second, changed])
    assert {:ok, result} = request(s, [body], Keyword.put(@point, :lat, 52.5201))
    assert_received {:query, q}
    assert q =~ "rel.r(id:11)->.cached;(.r; - .cached;);out tags center;.cached out tags;"
    assert result["elements"] == [way, Map.put(changed, "center", @center), @second]
  end

  test "a changed or unavailable generation discards partial geometry and refetches once", %{
    source: s
  } do
    for stamp <- [@next, nil, "invalid"] do
      cold(s)
      partial = data(stamp, [Map.delete(@first, "center")])
      full = data(stamp, [%{@first | "center" => @second["center"]}])
      assert {:ok, ^full} = request(s, [partial, full])
      assert_received {:query, warm}
      assert warm =~ "rel.r(id:11)"
      assert_received {:query, fallback}
      refute fallback =~ "rel.r(id:"
      Cachex.clear(:overpass_centers)
    end
  end

  test "missing timestamps, another source, disabled cache and filtered queries bypass reuse", %{
    source: s
  } do
    for _ <- 1..2 do
      assert {:ok, _} = request(s, [data(nil, [@first])])
      assert_received {:query, q}
      refute q =~ "rel.r(id:"
    end

    cold(s)
    cold(source())
    cold(s)

    assert {:ok, _} =
             request(s, [data(@base, [])], Keyword.put(@point, :osm_tags, ["amenity:cafe"]))

    assert_received {:query, q}
    assert q =~ "amenity"
    refute q =~ "rel.r(id:"
    System.put_env("OVERPASS_CENTER_CACHE", "false")
    cold(s)
  end

  test "a large response is returned intact without populating the cache", %{source: s} do
    many = for i <- 1..257, do: %{@first | "id" => i}
    body = data(@base, many)
    assert {:ok, ^body} = request(s, [body])
    assert_received {:query, _}
    assert {:ok, 0} = Cachex.size(:overpass_centers)
    cold(s)
  end

  test "reuse does not extend the lifetime and expired hints are ignored", %{source: s} do
    cold(s)
    {:ok, [key]} = Cachex.keys(:overpass_centers)
    {:ok, {url, stamp, centers, expires}} = Cachex.get(:overpass_centers, key)
    assert centers == %{11 => @center}
    assert {:ok, _} = request(s, [data(@base, [Map.delete(@first, "center")])])
    assert_received {:query, _}
    assert {:ok, {^url, ^stamp, ^centers, ^expires}} = Cachex.get(:overpass_centers, key)

    Cachex.put(
      :overpass_centers,
      key,
      {url, stamp, centers, System.monotonic_time(:millisecond) - 1}
    )

    cold(s)
  end

  test "a partial fallback does not reuse geometry after a dataset change", %{source: s} do
    cold(s)
    partial = data(@next, [Map.delete(@first, "center")])
    error = Map.put(partial, "remark", "runtime error: timeout")
    assert {:error, %Client.Unavailable{}} = request(s, [partial, error])
    assert {:ok, 0} = Cachex.size(:overpass_centers)
  end

  test "an upstream timeout never becomes a successful partial result", %{source: s} do
    cold(s)
    partial = Map.put(data(@base, []), "remark", "runtime error: timeout")
    assert {:error, %Client.Unavailable{}} = request(s, [partial])
  end
end
