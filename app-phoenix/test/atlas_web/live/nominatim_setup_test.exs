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
      Map.get(tags, :compose_result, {"", 0})
    end

    start_supervised!({DockerCompose, runner: runner, env_file: nil})

    start_supervised!(
      {RegionApplier,
       data_dir: dir,
       downloader: fn url, dest, _ ->
         send(parent, {:download, url})
         File.write!(dest, Path.basename(url))
         {:ok, dest}
       end,
       osmium_merge: fn path, sources, output ->
         File.write!(Path.expand(output, path), Enum.join(sources, "+"))
         {:ok, ""}
       end,
       osmium_convert: fn _, _, _ -> {:error, 1, "unexpected XML conversion"} end}
    )

    Phoenix.PubSub.subscribe(Atlas.PubSub, RegionApplier.topic())
    :ok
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
