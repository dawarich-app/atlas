defmodule Atlas.Maps.ReverseBatchTest do
  use ExUnit.Case, async: false
  alias Atlas.Maps.Reverse

  setup do
    Cachex.clear(:reverse_cache)
    bypass = Bypass.open()
    System.put_env("PHOTON_URL", "http://localhost:#{bypass.port}")
    System.put_env("PLACEHOLDER_URL", "http://localhost:#{bypass.port}")
    on_exit(fn -> Enum.each(["PHOTON_URL", "PLACEHOLDER_URL"], &System.delete_env/1) end)
    {:ok, bypass: bypass}
  end

  defp expect_reverse_ok(bypass) do
    Bypass.expect(bypass, fn conn ->
      case conn.request_path do
        "/reverse" ->
          Plug.Conn.resp(
            conn,
            200,
            ~s({"features":[{"geometry":{"coordinates":[13.4,52.5]},"properties":{"name":"X","city":"Y","country":"Z"}}]})
          )

        "/parser/search" ->
          Plug.Conn.resp(conn, 200, "[]")
      end
    end)
  end

  test "batch returns {:ok, summary} with one result per input coord and cache misses on first run",
       %{bypass: bypass} do
    expect_reverse_ok(bypass)

    coords = [%{lat: 52.5, lon: 13.4}, %{lat: 48.1, lon: 11.5}]
    assert {:ok, summary} = Reverse.batch(%{coords: coords})

    assert length(summary.results) == 2
    assert summary.cache_hits == 0
    assert summary.cache_misses == 2
    assert summary.upstream_errors == 0
  end

  test "a cached neighbor cannot supply the result for a different coordinate", %{bypass: bypass} do
    a = %{lat: 48.778647, lon: 9.177897}
    b = %{lat: 48.778624, lon: 9.177944}

    Bypass.stub(bypass, "GET", "/reverse", fn conn ->
      %{"lat" => lat, "lon" => lon} = Plug.Conn.fetch_query_params(conn).query_params
      point = %{lat: String.to_float(lat), lon: String.to_float(lon)}
      name = Map.fetch!(%{a => "West", b => "East"}, point)

      feature = %{
        geometry: %{coordinates: [point.lon, point.lat]},
        properties: %{name: name, city: "Stuttgart", country: "Germany"}
      }

      Plug.Conn.resp(conn, 200, Jason.encode!(%{features: [feature]}))
    end)

    for {first, second, expected} <- [{a, b, "East"}, {b, a, "West"}] do
      Cachex.clear(:reverse_cache)
      assert {:ok, %{cache_misses: 1}} = Reverse.batch(%{coords: [first]})
      assert {:ok, summary} = Reverse.batch(%{coords: [second]})
      assert [%{coord: ^second, here: %{name: ^expected}}] = summary.results
      assert summary.cache_misses == 1
      assert summary.cache_hits == 0
      assert {:ok, 1} = Cachex.size(:reverse_cache)
    end
  end

  test "an exact repeat reuses the result and echoes the new caller's id", %{bypass: bypass} do
    expect_reverse_ok(bypass)
    a = %{lat: 52.500011, lon: 13.400011, id: "original"}
    b = %{lat: "52.5000110", lon: "13.400011", id: "repeat"}

    assert {:ok, %{results: [original]}} = Reverse.batch(%{coords: [a], lang: "de"})
    assert {:ok, summary} = Reverse.batch(%{coords: [b], lang: "de"})
    assert summary.cache_hits == 1
    assert summary.cache_misses == 0
    assert summary.results == [%{original | id: "repeat"}]
  end

  test "matching only one coordinate is a miss within the same cell", %{bypass: bypass} do
    expect_reverse_ok(bypass)
    a = %{lat: 52.500011, lon: 13.400011}
    b = %{a | lat: 52.500012}
    c = %{b | lon: 13.400012}

    for point <- [a, b, c] do
      assert {:ok, %{cache_misses: 1, cache_hits: 0}} = Reverse.batch(%{coords: [point]})
    end
  end

  test "500 equivalent inputs share one request and keep individual IDs", %{bypass: bypass} do
    calls = :atomics.new(1, [])

    Bypass.stub(bypass, "GET", "/reverse", fn conn ->
      :atomics.add(calls, 1, 1)
      Plug.Conn.resp(conn, 200, ~s({"features":[]}))
    end)

    coords =
      for i <- 1..500 do
        lat = if rem(i, 2) == 0, do: "52.5000", else: 52.5
        %{"id" => i, "lat" => lat, "lon" => 13}
      end

    assert {:ok, first} = Reverse.batch(%{coords: coords})
    assert :atomics.get(calls, 1) == 1
    assert {first.cache_misses, first.cache_hits, first.upstream_errors} == {1, 499, 0}
    assert Enum.map(first.results, & &1.id) == Enum.to_list(1..500)
    assert Enum.all?(first.results, &(&1.coord == %{lat: 52.5, lon: 13.0}))

    assert {:ok, warm} = Reverse.batch(%{coords: Enum.reverse(coords)})
    assert warm.results == Enum.reverse(first.results)
    assert {warm.cache_misses, warm.cache_hits} == {0, 500}
    assert :atomics.get(calls, 1) == 1
  end

  test "interleaved repeats preserve errors and distinguish neighbors in one cell", %{
    bypass: bypass
  } do
    Bypass.stub(bypass, "GET", "/reverse", fn conn ->
      %{"lat" => lat} = Plug.Conn.fetch_query_params(conn).query_params

      feature = %{
        geometry: %{coordinates: [13.4, String.to_float(lat)]},
        properties: %{name: lat, city: "Berlin", country: "Germany"}
      }

      Plug.Conn.resp(conn, 200, Jason.encode!(%{features: [feature]}))
    end)

    coords = [
      %{lat: 52.500011, lon: 13.4, id: "a"},
      %{lat: "bad", lon: 13.4, id: "bad"},
      %{lat: 52.500012, lon: 13.4, id: "b"},
      %{lat: "52.5000110", lon: "13.4", id: "again"}
    ]

    assert {:ok, s} = Reverse.batch(%{coords: coords, lang: "de"})
    assert [a, bad, b, again] = s.results
    assert a.here.name == "52.500011"
    assert b.here.name == "52.500012"
    assert again == %{a | id: "again"}

    assert bad == %{
             id: "bad",
             error: "lat must be numeric",
             coord: %{raw_lat: "bad", raw_lon: 13.4}
           }

    assert {s.cache_misses, s.cache_hits, s.upstream_errors} == {2, 1, 1}
  end

  test "shared failures count per affected input and are retried on the next batch", %{
    bypass: bypass
  } do
    calls = :atomics.new(1, [])

    Bypass.stub(bypass, "GET", "/reverse", fn conn ->
      case :atomics.add_get(calls, 1, 1) do
        1 -> Plug.Conn.resp(conn, 503, "unavailable")
        _ -> Plug.Conn.resp(conn, 200, ~s({"features":[]}))
      end
    end)

    coords = for i <- 1..3, do: %{id: i, lat: 52.5, lon: 13.4}
    assert {:ok, failed} = Reverse.batch(%{coords: coords})
    assert :atomics.get(calls, 1) == 1
    assert {failed.cache_misses, failed.cache_hits, failed.upstream_errors} == {3, 0, 3}
    assert Enum.map(failed.results, & &1.id) == [1, 2, 3]
    assert Enum.all?(failed.results, &(is_nil(&1.here) and &1.admin == %{}))
    assert {:ok, retry} = Reverse.batch(%{coords: coords})
    assert {retry.cache_misses, retry.cache_hits, retry.upstream_errors} == {1, 2, 0}
    assert :atomics.get(calls, 1) == 2
  end

  test "batch returns {:error, :too_many, 500} when over MAX_COORDS=500" do
    coords = for n <- 1..501, do: %{lat: 52.0 + n / 10_000, lon: 13.0 + n / 10_000}
    assert {:error, :too_many, 500} = Reverse.batch(%{coords: coords})
  end

  test "batch accepts exactly MAX_COORDS=500 items", %{bypass: bypass} do
    Bypass.stub(bypass, "GET", "/reverse", fn conn ->
      Plug.Conn.resp(conn, 200, ~s({"features":[]}))
    end)

    Bypass.stub(bypass, "GET", "/parser/search", fn conn -> Plug.Conn.resp(conn, 200, "[]") end)

    coords = for n <- 1..500, do: %{lat: 52.0 + n / 100_000, lon: 13.0 + n / 100_000}
    assert {:ok, summary} = Reverse.batch(%{coords: coords})
    assert length(summary.results) == 500
  end

  test "batch separates cache by lang", %{bypass: bypass} do
    expect_reverse_ok(bypass)

    coord = [%{lat: 52.5, lon: 13.4}]

    {:ok, result_en} = Reverse.batch(%{coords: coord})
    assert result_en.cache_misses == 1

    {:ok, result_de} = Reverse.batch(%{coords: coord, lang: "de"})
    assert result_de.cache_misses == 1
  end

  test "batch echoes per-coord id in result", %{bypass: bypass} do
    expect_reverse_ok(bypass)

    coords = [
      %{lat: 52.5, lon: 13.4, id: "point-1"},
      %{lat: 48.1, lon: 11.5, id: "point-2"}
    ]

    {:ok, summary} = Reverse.batch(%{coords: coords})
    ids = Enum.map(summary.results, & &1.id)
    assert ids == ["point-1", "point-2"]
  end

  test "batch per-item bad-input does not halt rest of batch", %{bypass: bypass} do
    expect_reverse_ok(bypass)

    coords = [
      %{lat: 52.5, lon: 13.4, id: "good"},
      %{lat: "not-a-number", lon: 13.4, id: "bad"},
      %{lat: 48.1, lon: 11.5, id: "good2"}
    ]

    {:ok, summary} = Reverse.batch(%{coords: coords})
    assert length(summary.results) == 3

    [r1, r2, r3] = summary.results
    assert r1.id == "good"
    assert is_map(r1.here)

    assert r2.id == "bad"
    assert r2.error =~ "numeric"
    # Echo raw input
    assert r2.coord == %{raw_lat: "not-a-number", raw_lon: 13.4}

    assert r3.id == "good2"
  end

  test "batch accepts string lat/lon via Float.parse", %{bypass: bypass} do
    expect_reverse_ok(bypass)

    coords = [%{lat: "52.5", lon: "13.4", id: "str"}]
    {:ok, summary} = Reverse.batch(%{coords: coords})

    [r] = summary.results
    assert r.id == "str"
    assert r.coord == %{lat: 52.5, lon: 13.4}
    refute Map.has_key?(r, :error)
  end

  test "batch uses 30-day TTL on cache entries", %{bypass: bypass} do
    expect_reverse_ok(bypass)

    coord = [%{lat: 52.5, lon: 13.4}]
    assert {:ok, _} = Reverse.batch(%{coords: coord})

    assert {:ok, [key]} = Cachex.keys(:reverse_cache)

    {:ok, ttl} = Cachex.ttl(:reverse_cache, key)
    # ~30 days in ms; allow a window for test execution time
    assert ttl > :timer.hours(720) - :timer.minutes(5)
    assert ttl <= :timer.hours(720)
  end

  test "batch ignores old grid entries and stores opaque cache identifiers", %{bypass: bypass} do
    expect_reverse_ok(bypass)
    old_key = "rg:v1:52.5:13.4:default"
    Cachex.put(:reverse_cache, old_key, %{here: nil, admin: %{}})

    assert {:ok, %{cache_misses: 1, results: [%{here: %{name: "X"}}]}} =
             Reverse.batch(%{coords: [%{lat: 52.500011, lon: 13.400011}]})

    {:ok, keys} = Cachex.keys(:reverse_cache)
    assert [key] = keys -- [old_key]
    assert <<"rg:v2:", _::binary-size(32)>> = key
    assert {:ok, %{fingerprint: <<_::binary-size(32)>>} = entry} = Cachex.get(:reverse_cache, key)
    assert Enum.sort(Map.keys(entry)) == [:admin, :fingerprint, :here]
  end
end
