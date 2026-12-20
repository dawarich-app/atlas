defmodule AtlasWeb.NominatimSetupTest do
  use AtlasWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Atlas.Control.{
    DockerCompose,
    Nominatim,
    Parsers,
    RegionApplier,
    RegionSelection,
    Seeder,
    Service,
    ServiceCoverage,
    ServiceState
  }

  alias Atlas.Repo

  @toggle "input[phx-click=toggle_service][phx-value-name=nominatim]"
  @apply "button[phx-click=apply_selection]"
  @moduletag :tmp_dir

  setup %{tmp_dir: dir} = tags do
    for key <- ~w(ATLAS_MANAGE_NOMINATIM NOMINATIM_URL NOMINATIM_COVERAGE_REGIONS) do
      old = System.get_env(key)
      on_exit(fn -> if old, do: System.put_env(key, old), else: System.delete_env(key) end)
    end

    System.put_env("ATLAS_MANAGE_NOMINATIM", "true")
    System.delete_env("NOMINATIM_URL")
    System.put_env("NOMINATIM_COVERAGE_REGIONS", "External")
    RegionSelection.clear()
    RegionSelection.mark_applied!()
    Repo.insert!(%Service{name: "nominatim", profile: "geocoding"})
    start_supervised!({Registry, keys: :unique, name: Atlas.Control.Registry})
    start_supervised!({ServiceState, {"nominatim", "geocoding", Parsers.Nominatim}})
    parent = self()

    runner = fn "docker", args ->
      send(parent, {:compose, args})

      case args do
        ["compose", "ps", "-a", "-q", "valhalla"] -> {"routing-container", 0}
        _ -> Map.get(tags, :compose_result, {"", 0})
      end
    end

    start_supervised!({DockerCompose, runner: runner, env_file: nil})

    validations = :atomics.new(1, [])

    start_supervised!(
      {RegionApplier,
       data_dir: dir,
       validate_input: fn file ->
         File.read!(file) != "corrupt" and not Map.get(tags, :invalid_input, false) and
           :atomics.add_get(validations, 1, 1) != tags[:fail_validation]
       end,
       downloader: fn url, dest, _ ->
         unless File.exists?(dest) do
           send(parent, {:download, url})
           File.write!(dest, Path.basename(url))
         end

         {:ok, dest}
       end,
       osmium_merge: &merge_sources/3,
       osmium_convert: fn _, _, _ -> {:error, 1, "unexpected XML conversion"} end}
    )

    Phoenix.PubSub.subscribe(Atlas.PubSub, RegionApplier.topic())
    :ok
  end

  defp merge_sources(path, sources, output) do
    if Enum.any?(sources, &(File.read!(Path.join(path, &1)) == "corrupt")) do
      {:error, 1, "invalid PBF"}
    else
      File.write!(Path.expand(output, path), Enum.join(sources, "+"))
      {:ok, ""}
    end
  end

  test "retrying a failed merge downloads only the corrupt source", %{conn: conn, tmp_dir: dir} do
    sources = Path.join(dir, "osm/sources")
    File.mkdir_p!(sources)
    File.write!(Path.join(sources, "Berlin.osm.pbf"), "corrupt")
    RegionSelection.toggle("berlin")
    RegionSelection.toggle("germany")
    {:ok, view, _} = live(conn, ~p"/?tab=settings")
    view |> element(@toggle) |> render_click()
    view |> element(@apply) |> render_click()
    assert_receive {:apply_error, %{phase: :merging}}, 2000
    assert_received {:download, germany}
    assert germany =~ "germany-latest"
    assert File.exists?(Path.join(sources, "Berlin.osm.pbf.invalid"))
    view |> element("#retry-nominatim") |> render_click()
    assert_receive {:apply_done, _}, 2000
    assert_received {:download, berlin}
    assert berlin =~ "Berlin.osm.pbf"
    refute_received {:download, _}
  end

  @tag invalid_input: true
  test "an invalid replacement never starts the old dataset on reboot", %{tmp_dir: dir} do
    File.mkdir_p!(Path.join(dir, "osm"))
    path = Path.join(dir, "osm/nominatim.osm.pbf")
    File.write!(path, "old")
    assert {:ok, _} = RegionApplier.start(["berlin"], install_nominatim: true)
    assert_receive {:apply_error, %{phase: :staging}}, 2000
    assert File.read!(path) == "old"
    assert File.exists?(Path.join(dir, "osm/sources/Berlin.osm.pbf.invalid"))
    refute Repo.get_by!(Service, name: "nominatim").enabled
    refute_received {:compose, _}

    stop_supervised!(ServiceState)
    start_supervised!({ServiceState, {"nominatim", "geocoding", Parsers.Nominatim}})
    ServiceState.reconcile("nominatim")
    assert_receive {:compose, ["compose", "ps", "-q", "--status", "running", "nominatim"]}
    refute ServiceState.snapshot("nominatim").enabled?
    refute_receive {:compose, ["compose", "up" | _]}
  end

  test "preparation is transient until the selected input is staged" do
    assert :ok = ServiceState.prepare_nominatim()
    refute Repo.get_by!(Service, name: "nominatim").enabled
    assert is_nil(Nominatim.url())
    assert :ok = ServiceState.nominatim_failed()
    refute ServiceState.snapshot("nominatim").enabled?
  end

  test "later routing activation stages the applied region before starting Valhalla", %{
    conn: conn,
    tmp_dir: dir
  } do
    Repo.insert!(%Service{name: "valhalla", profile: "routing"})
    start_supervised!({ServiceState, {"valhalla", "routing", Parsers.Valhalla}}, id: :routing)
    RegionSelection.toggle("berlin")
    {:ok, view, _} = live(conn, ~p"/?tab=settings")
    view |> element(@toggle) |> render_click()
    view |> element(@apply) |> render_click()
    assert_receive {:apply_done, _}, 2000
    refute File.exists?(Path.join(dir, "valhalla/region.osm.pbf"))
    render_hook(view, "clear_regions", %{})
    view |> element(@apply) |> render_click()
    view |> element("input[phx-click=toggle_service][phx-value-name=valhalla]") |> render_click()
    assert view |> element(@apply) |> render_click() =~ "Applying region berlin"
    assert_receive {:compose, ["compose", "up", "-d", "valhalla"]}, 2000
    assert_receive {:apply_done, _}, 2000
    assert RegionApplier.deferred_regions("valhalla") == []
    assert File.read!(Path.join(dir, "valhalla/region.osm.pbf")) == "Berlin.osm.pbf"
  end

  @tag fail_validation: 2
  test "a failed replacement can be retried while the old region is still serving", %{
    conn: conn,
    tmp_dir: dir
  } do
    RegionSelection.toggle("berlin")
    {:ok, view, _} = live(conn, ~p"/?tab=settings")
    view |> element(@toggle) |> render_click()
    view |> element(@apply) |> render_click()
    assert_receive {:apply_done, _}, 2000
    ServiceState.feed("nominatim", "Application startup complete.")
    assert ServiceState.snapshot("nominatim").ready?

    RegionSelection.clear()
    RegionSelection.toggle("germany")
    render_hook(view, "apply_selection", %{})
    assert_receive {:apply_error, %{phase: :staging}}, 2000
    assert ServiceState.snapshot("nominatim").ready?
    assert File.read!(Path.join(dir, "osm/nominatim.osm.pbf")) == "Berlin.osm.pbf"
    {:ok, refreshed, _} = live(conn, ~p"/?tab=settings")
    refreshed |> element("#retry-nominatim") |> render_click()
    assert_receive {:apply_done, %{regions: ["germany"]}}, 2000
    refute has_element?(refreshed, "#retry-nominatim")
    refute File.read!(Path.join(dir, "osm/nominatim.osm.pbf")) == "Berlin.osm.pbf"
  end

  @tag fail_validation: 1
  test "retrying a shared install also stages the new routing input", %{conn: conn, tmp_dir: dir} do
    Repo.insert!(%Service{name: "valhalla", profile: "routing", enabled: true})
    start_supervised!({ServiceState, {"valhalla", "routing", Parsers.Valhalla}}, id: :routing)
    RegionSelection.toggle("berlin")
    {:ok, view, _} = live(conn, ~p"/?tab=settings")
    view |> element(@toggle) |> render_click()
    view |> element(@apply) |> render_click()
    assert_receive {:apply_error, %{phase: :staging}}, 2000
    view |> element("#retry-nominatim") |> render_click()
    assert_receive {:apply_done, _}, 2000
    assert_received {:apply_restarting, ["nominatim", "valhalla"]}
    File.rm!(Path.join(dir, "osm/sources/Berlin.osm.pbf"))

    summary =
      ServiceCoverage.summary(data_dir: dir, health: %{capabilities: %{"nominatim" => "up"}})

    assert [region] = summary.capabilities.nominatim.regions
    assert region =~ "Berlin"

    for file <- ~w(osm/nominatim.osm.pbf valhalla/region.osm.pbf) do
      assert File.read!(Path.join(dir, file)) == "Berlin.osm.pbf"
    end
  end

  @tag compose_result: {"image pull failed", 1}
  test "an unsuccessful import can be retried in Settings", %{conn: conn} do
    RegionSelection.toggle("berlin")
    {:ok, view, _} = live(conn, ~p"/?tab=settings")
    view |> element(@toggle) |> render_click()
    view |> element(@apply) |> render_click()
    assert_receive {:apply_error, _}, 2000
    assert_received {:apply_restarting, ["nominatim"]}
    assert has_element?(view, "#retry-nominatim")
    view |> element("#retry-nominatim") |> render_click()
    assert_receive {:apply_restarting, ["nominatim"]}
    assert_receive {:apply_error, _}, 2000
  end

  test "install requires regions and imports a changed shared selection", %{
    conn: conn,
    tmp_dir: dir
  } do
    assert is_nil(Nominatim.url())
    assert Enum.any?(Seeder.known_services(), &(&1.name == "nominatim"))
    {:ok, view, _} = live(conn, ~p"/?tab=settings")
    view |> element("button[aria-controls=settings-tab-services]") |> render_click()
    view |> element(@toggle) |> render_click()
    assert has_element?(view, @apply <> "[disabled]")
    render_hook(view, "apply_selection", %{})
    refute ServiceState.snapshot("nominatim").enabled?
    refute_received {:compose, _}

    view |> element("#nominatim-choose-regions") |> render_click()
    assert has_element?(view, "button[aria-controls=settings-tab-region][aria-pressed=true]")
    view |> form("form[phx-change=region_search]", q: "berlin") |> render_change()
    view |> element("#region-select-berlin") |> render_click()
    assert has_element?(view, "#nominatim-import-warning", "Berlin")
    view |> element(@apply) |> render_click()
    assert_receive {:apply_done, %{regions: ["berlin"]}}, 2000
    assert_received {:compose, ["compose", "up", "-d", "--force-recreate", "nominatim"]}
    assert_received {:download, "https://" <> _}
    refute_received {:download, _}
    assert Nominatim.url() == "http://nominatim:8080"
    assert File.read!(Path.join(dir, "osm/nominatim.osm.pbf")) == "Berlin.osm.pbf"

    view |> form("form[phx-change=region_search]", q: "germany") |> render_change()
    view |> element("#region-select-germany") |> render_click()
    view |> element(@apply) |> render_click()
    assert_receive {:apply_done, %{regions: ["berlin", "germany"]}}, 2000
    assert_received {:compose, ["compose", "up", "-d", "--force-recreate", "nominatim"]}
    assert File.read!(Path.join(dir, "osm/nominatim.osm.pbf")) =~ "Berlin.osm.pbf+"

    summary =
      ServiceCoverage.summary(data_dir: dir, health: %{capabilities: %{"nominatim" => "up"}})

    assert [berlin, germany] = summary.capabilities.nominatim.regions
    assert berlin =~ "Berlin"
    assert germany =~ "Germany"

    view |> element(@toggle) |> render_click()
    view |> element(@apply) |> render_click()
    assert_receive {:compose, ["compose", "stop", "nominatim"]}
    assert is_nil(Nominatim.url())
    assert File.exists?(Path.join(dir, "osm/nominatim.osm.pbf"))
  end

  test "install on an already applied selection leaves other services alone", %{
    conn: conn,
    tmp_dir: dir
  } do
    RegionSelection.toggle("berlin")
    RegionSelection.mark_applied!()
    File.mkdir_p!(Path.join(dir, "osm"))
    current = Path.join(dir, "osm/current.osm.pbf")
    File.write!(current, "other")
    {:ok, view, _} = live(conn, ~p"/?tab=settings")
    view |> element(@toggle) |> render_click()
    view |> element(@apply) |> render_click()
    assert_receive {:apply_done, _}, 2000
    assert_received {:apply_restarting, ["nominatim"]}
    assert File.read!(current) == "other"
    refute File.exists?(Path.join(dir, "valhalla/region.osm.pbf"))
    refute File.exists?(Path.join(dir, "otp/region.osm.pbf"))
  end

  @tag compose_result: {"image pull failed", 1}
  test "a Compose failure reaches the apply log and the service card" do
    assert {:ok, _} = RegionApplier.start(["berlin"], install_nominatim: true)
    assert_receive {:apply_error, %{phase: :restarting, reason: reason}}, 2000
    assert reason =~ "image pull failed"
    assert %{status: :error, last_error: "image pull failed"} = ServiceState.snapshot("nominatim")
  end

  test "external URL takes precedence even with an enabled local row", %{conn: conn} do
    ServiceState.prepare_nominatim()
    ServiceState.nominatim_result({:ok, ""})
    System.put_env("NOMINATIM_URL", "https://example.test/geo")
    {:ok, view, _} = live(conn, ~p"/?tab=settings")
    refute has_element?(view, @toggle)
    assert render(view) =~ "external server"
    assert Nominatim.url() == "https://example.test/geo"

    assert {:error, :nominatim_unavailable} =
             RegionApplier.start(["berlin"], install_nominatim: true)

    refute_received {:compose, _}
  end

  test "log phases reset readiness when a new import starts" do
    ServiceState.prepare_nominatim()

    for {line, status} <- [
          {"Reading OSM extract", :building},
          {"Application startup complete.", :ready},
          {"Atlas Nominatim checking input", :starting},
          {"Atlas Nominatim error: missing data", :error}
        ] do
      ServiceState.feed("nominatim", line)
      assert ServiceState.snapshot("nominatim").status == status
    end
  end
end
