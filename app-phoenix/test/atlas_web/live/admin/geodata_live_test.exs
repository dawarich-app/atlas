defmodule AtlasWeb.Admin.GeodataLiveTest do
  use AtlasWeb.ConnCase, async: false
  import Phoenix.LiveViewTest
  alias Atlas.Control.GeodataSchedules, as: Schedules

  @path "/internal/geodata/schedule"
  @token String.duplicate("x", 40)
  @weekly %{"kind" => "weekly", "day" => "Tue", "at" => "03:00"}

  setup %{tmp_dir: dir} do
    policy = Path.join(dir, "policy.json")
    keys = Path.join(dir, "keys.json")

    spec = %{
      label: "Routing graph",
      zone: "Europe/Berlin",
      kinds: ["weekly", "daily"],
      default: @weekly
    }

    File.write!(
      policy,
      Jason.encode!(%{
        datasets: %{
          routing: %{host: "east", publication: "Manual approval", schedule: %{graph: spec}},
          search: %{host: "west", publication: "Manual approval", schedule: %{index: spec}},
          places: %{host: "west", publication: "OSM", schedule: "continuous"}
        }
      })
    )

    File.write!(keys, Jason.encode!(%{east: @token, west: String.duplicate("w", 42)}))

    env = %{
      "ADMIN_USERNAME" => "ops",
      "ADMIN_PASSWORD" => "test",
      "ATLAS_GEODATA_POLICY" => policy,
      "ATLAS_GEODATA_TOKENS" => keys
    }

    old = Map.new(env, fn {k, _} -> {k, System.get_env(k)} end)
    System.put_env(env)

    on_exit(fn ->
      for {k, v} <- old, do: if(v, do: System.put_env(k, v), else: System.delete_env(k))
    end)

    {:ok,
     admin: put_req_header(build_conn(), "authorization", "Basic " <> Base.encode64("ops:test"))}
  end

  @moduletag :tmp_dir

  test "a shared schedule has one editor and one timer, with two source reports", %{admin: admin} do
    file = System.fetch_env!("ATLAS_GEODATA_POLICY")
    job = %{label: "Ranking", zone: "UTC", kinds: ["weekly"], default: @weekly}
    wiki = %{tool: "nominatim", host: "east", publication: "Automatic", schedule: %{ranking: job}}
    raster = %{wiki | schedule: %{shared_with: "ranking", label: "Raster"}}

    write = fn shared ->
      File.write!(file, Jason.encode!(%{datasets: %{wiki: wiki, raster: shared}}))
    end

    write.(raster)
    {:ok, view, _} = live(admin, "/admin/geodata")
    assert has_element?(view, "#job-raster a[href='#job-ranking']", "Shared schedule")
    refute has_element?(view, "#schedule-raster")
    assert :error = Schedules.save("raster", Schedules.revision(nil), @weekly)
    view |> form("#schedule-ranking", timing: %{day: "Fri"}) |> render_submit()
    plan = get(agent(), @path) |> json_response(200)
    assert Map.keys(plan["jobs"]) == ["ranking"]
    assert plan["jobs"]["ranking"]["day"] == "Fri"
    now = System.system_time(:second)
    report = %{checked_at: now, updated_at: now - 60, refresh_ok: true}
    reports = %{wiki: report, raster: %{report | updated_at: now - 120, refresh_ok: false}}
    assert post(agent(), @path, %{revision: plan["revision"], datasets: reports}).status == 204

    datasets =
      get(build_conn(), "/api/v1/auto-updates")
      |> json_response(200)
      |> get_in(~w(data tools nominatim datasets))

    assert datasets["wiki"]["schedules"] == plan["jobs"]
    assert datasets["raster"]["schedules"] == plan["jobs"]
    assert datasets["wiki"]["health"] == "Healthy"
    assert datasets["raster"]["health"] == "Failed"
    refute datasets["wiki"]["last_updated_at"] == datasets["raster"]["last_updated_at"]

    for bad <- [
          %{raster | host: "west"},
          %{raster | tool: "other"},
          put_in(raster, [:schedule, :shared_with], "missing"),
          put_in(raster, [:schedule, :shared_with], "raster")
        ] do
      write.(bad)
      assert :error = Schedules.catalog()
    end
  end

  test "active data health and verification are independent of timer sync", %{admin: admin} do
    plan = get(agent(), @path) |> json_response(200)
    now = System.system_time(:second)

    report = %{
      "updated_at" => now - 60,
      "verified_at" => now - 45,
      "checked_at" => now,
      "refresh_ok" => true
    }

    post_report = fn r ->
      post(agent(), @path, %{revision: plan["revision"], datasets: %{routing: r}}).status
    end

    assert post_report.(%{report | "verified_at" => now + 600}) == 422
    assert post_report.(report) == 204
    {:ok, view, _} = live(admin, "/admin/geodata")
    assert has_element?(view, "#health-graph", "Healthy")
    assert has_element?(view, "#health-graph", "Source verified")
    assert has_element?(view, "#health-index", "Missing")
    assert post_report.(%{report | "refresh_ok" => false}) == 204
    send(view.pid, :sync)
    assert render(view) =~ "Applied"
    assert has_element?(view, "#health-graph", "Failed")
    assert Schedules.health(%{max_verify_seconds: 30}, report, now) == "Verification overdue"
    assert Schedules.health(%{max_age_seconds: 30}, report, now) == "Stale"
    assert Schedules.health(%{max_age_seconds: 30}, report, now + 601) == "Collector overdue"
  end

  defp agent, do: put_req_header(build_conn(), "authorization", "Bearer " <> @token)

  test "admin edit persists, scoped agent confirms only the current revision", %{admin: admin} do
    assert get(build_conn(), "/admin/geodata").status == 401
    assert get(build_conn(), @path).status == 403
    assert post(agent(), @path, %{revision: "bad"}).status == 409
    plan = get(agent(), @path) |> json_response(200)
    assert Map.keys(plan["jobs"]) == ["graph"]
    assert plan["host"] == "east"
    assert post(agent(), @path, %{revision: plan["revision"]}).status == 204
    {:ok, view, html} = live(admin, "/admin/geodata")
    assert html =~ "Applied"
    assert html =~ "Continuous replication"
    refute has_element?(view, "#schedule-places")

    assert view |> form("#schedule-graph", timing: %{day: "Thu", at: "01:20"}) |> render_submit() =~
             "Pending sync"

    assert post(agent(), @path, %{revision: plan["revision"]}).status == 409
    next = get(agent(), @path) |> json_response(200)

    assert next["jobs"]["graph"] == %{
             "day" => "Thu",
             "kind" => "weekly",
             "at" => "01:20",
             "zone" => "Europe/Berlin"
           }

    assert post(agent(), @path, %{revision: next["revision"]}).status == 204
    send(view.pid, :sync)
    assert render(view) =~ "Applied"
    assert view |> form("#schedule-graph", timing: %{kind: "daily"}) |> render_change() =~ "Daily"
    refute has_element?(view, "#day-graph")
    assert view |> form("#schedule-graph") |> render_submit() =~ "Schedule saved"

    assert get(agent(), @path) |> json_response(200) |> get_in(["jobs", "graph", "kind"]) ==
             "daily"
  end

  test "hourly replication uses a minute picker, scoped plan and public schedule", %{admin: admin} do
    file = System.fetch_env!("ATLAS_GEODATA_POLICY")
    timing = %{"kind" => "hourly", "day" => "", "at" => "00:10"}
    job = %{label: "OSM", zone: "UTC", kinds: ["hourly"], default: timing}
    dataset = %{host: "east", publication: "Automatic", schedule: %{replication: job}}
    File.write!(file, Jason.encode!(%{datasets: %{nominatim: dataset}}))
    {:ok, view, _} = live(admin, "/admin/geodata")
    assert has_element?(view, "select#time-replication option[selected][value='00:10']")
    refute has_element?(view, "#day-replication")

    for bad <- [%{"at" => "01:10"}, %{"at" => "00:60"}, %{"day" => "Mon"}, %{"kind" => "daily"}] do
      assert :invalid =
               Schedules.save("replication", Schedules.revision(timing), Map.merge(timing, bad))
    end

    assert view |> form("#schedule-replication", timing: %{at: "00:59"}) |> render_submit() =~
             "Schedule saved"

    expected = Map.merge(timing, %{"at" => "00:59", "zone" => "UTC"})

    assert get(agent(), @path) |> json_response(200) |> get_in(["jobs", "replication"]) ==
             expected

    assert get(build_conn(), "/api/v1/auto-updates")
           |> json_response(200)
           |> get_in(~w(data tools nominatim datasets nominatim schedules replication)) ==
             expected
  end

  test "saving another row keeps the revision of an unsaved draft", %{admin: admin} do
    {:ok, view, _} = live(admin, "/admin/geodata")
    view |> form("#schedule-index", timing: %{day: "Wed"}) |> render_change()
    assert :ok = Schedules.save("index", Schedules.revision(@weekly), %{@weekly | "day" => "Thu"})

    assert view |> form("#schedule-graph", timing: %{day: "Fri"}) |> render_submit() =~
             "Schedule saved"

    assert view |> form("#schedule-index", timing: %{at: "06:00"}) |> render_change() =~
             "Unsaved changes"

    assert view |> form("#schedule-index") |> render_submit() =~ "outdated schedule"

    assert {:ok, jobs} = Schedules.catalog()
    assert jobs["index"].timing == %{@weekly | "day" => "Thu"}
    assert jobs["graph"].timing["day"] == "Fri"
  end

  test "credentials are scoped and old acknowledgements expire" do
    assert get(
             put_req_header(
               build_conn(),
               "authorization",
               "Bearer " <> String.duplicate("z", 40)
             ),
             @path
           ).status == 403

    {:ok, jobs} = Schedules.catalog()
    assert Schedules.status(jobs, "east") == "Awaiting first sync"

    {:ok, _} =
      Atlas.Settings.set(
        "geodata.applied.east",
        Jason.encode!(%{seen: System.system_time(:second) - 601})
      )

    assert Schedules.status(jobs, "east") == "Sync overdue"

    File.write!(
      System.fetch_env!("ATLAS_GEODATA_TOKENS"),
      Jason.encode!(%{west: @token, east: @token})
    )

    assert get(agent(), @path).status == 403
  end

  test "rejects invalid input, stale forms, and edits to continuous replication" do
    rev = Schedules.revision(@weekly)

    for attrs <- [
          %{"at" => "24:00"},
          %{"day" => "Sun\nUnit=other"},
          %{"kind" => "monthly"},
          %{"command" => "anything"}
        ] do
      assert :invalid = Schedules.save("graph", rev, Map.merge(@weekly, attrs))
    end

    assert :error = Schedules.save("places", rev, @weekly)
    assert :ok = Schedules.save("graph", rev, %{@weekly | "day" => "Mon"})
    assert :invalid = Schedules.save("graph", rev, @weekly)
    System.delete_env("ATLAS_GEODATA_POLICY")
    assert get(agent(), @path).status == 403
  end
end
