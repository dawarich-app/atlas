defmodule AtlasWeb.Api.V1.AutoUpdatesControllerTest do
  use AtlasWeb.ConnCase, async: false
  alias Atlas.Control.{GeodataSchedules, Service}
  alias Atlas.Repo

  @moduletag :tmp_dir
  @token String.duplicate("x", 40)
  @weekly %{"kind" => "weekly", "day" => "Tue", "at" => "03:00"}
  @report %{"updated_at" => 1_700_000_000, "checked_at" => 1_710_000_000, "refresh_ok" => true}

  setup %{tmp_dir: dir} do
    policy = Path.join(dir, "policy.json")
    keys = Path.join(dir, "tokens.json")
    env = %{"ATLAS_GEODATA_POLICY" => policy, "ATLAS_GEODATA_TOKENS" => keys}
    old = Map.new(env, fn {k, _} -> {k, System.get_env(k)} end)
    System.put_env(env)

    on_exit(fn ->
      for {k, v} <- old, do: if(v, do: System.put_env(k, v), else: System.delete_env(k))
    end)

    job = %{label: "Private label", zone: "UTC", kinds: ["weekly"], default: @weekly}

    data = %{
      tool: "routing",
      host: "private-node",
      publication: "Secret note",
      publication_mode: "manual",
      max_age_seconds: 12_345,
      schedule: %{check: job, build: job}
    }

    other = %{host: "other", publication: "Private", schedule: "continuous"}

    File.write!(
      policy,
      Jason.encode!(%{
        datasets: %{roads: data, rail: %{data | schedule: %{import: job}}, places: other}
      })
    )

    File.write!(
      keys,
      Jason.encode!(%{"private-node" => @token, "other" => String.duplicate("y", 40)})
    )

    Repo.insert!(%Service{
      name: "routing",
      profile: "x",
      auto_update_enabled: true,
      update_schedule_cron: "0 1 * * *",
      dataset_updated_at: ~U[2024-01-02 00:00:00Z],
      last_update_check_at: ~U[2024-01-03 00:00:00Z],
      last_update_status: "failure",
      last_update_error: "Secret error"
    })

    Repo.insert!(%Service{name: "search", profile: "x"})
    :ok
  end

  defp snapshot, do: get(build_conn(), ~p"/api/v1/auto-updates") |> json_response(200)

  defp report(datasets) do
    conn = put_req_header(build_conn(), "authorization", "Bearer " <> @token)
    plan = get(conn, "/internal/geodata/schedule") |> json_response(200)

    conn
    |> put_req_header("content-type", "application/json")
    |> post(
      "/internal/geodata/schedule",
      Jason.encode!(%{revision: plan["revision"], datasets: datasets})
    )
  end

  test "groups jobs by tool and dataset, independent of successful image pull dates" do
    assert report(%{roads: @report}).status == 204
    body = snapshot()
    assert body["meta"]["timestamp"]
    assert body["data"]["policy"] == "configured"
    tools = body["data"]["tools"]

    assert tools["routing"]["image"] == %{
             "enabled" => true,
             "cron" => "0 1 * * *",
             "zone" => "UTC",
             "last_updated_at" => "2024-01-02T00:00:00Z",
             "last_checked_at" => "2024-01-03T00:00:00Z",
             "last_status" => "failure"
           }

    refute tools["search"]["image"]["enabled"]
    assert tools["search"]["image"]["last_updated_at"] == nil
    assert tools["places"]["image"] == nil

    assert tools["places"]["datasets"]["places"]["schedules"] == %{
             "places" => %{"kind" => "continuous"}
           }

    assert tools["routing"]["datasets"]["rail"]["last_updated_at"] == nil
    roads = tools["routing"]["datasets"]["roads"]
    assert roads["last_updated_at"] == "2023-11-14T22:13:20Z"
    assert roads["last_checked_at"] == "2024-03-09T16:00:00Z"
    assert roads["refresh_ok"] and roads["sync_status"] == "Applied"
    assert roads["publication_mode"] == "manual"
    assert roads["max_age_seconds"] == 12_345
    assert roads["schedules"]["build"] == Map.put(@weekly, "zone", "UTC")
    assert roads["schedules"]["check"] == roads["schedules"]["build"]

    for hidden <- [@token, "private-node", "Private", "Secret"],
        do: refute(Jason.encode!(body) =~ hidden)

    assert :ok =
             GeodataSchedules.save("build", GeodataSchedules.revision(@weekly), %{
               @weekly
               | "day" => "Fri"
             })

    pending = snapshot()["data"]["tools"]["routing"]["datasets"]["roads"]
    assert pending["schedules"]["build"]["day"] == "Fri"
    assert pending["sync_status"] == "Pending sync"
    assert pending["last_updated_at"] == roads["last_updated_at"]
  end

  test "verification does not advance source time or hide a missing heartbeat" do
    assert report(%{roads: Map.put(@report, "verified_at", 1_709_999_940)}).status == 204
    roads = snapshot()["data"]["tools"]["routing"]["datasets"]["roads"]
    assert roads["last_updated_at"] == "2023-11-14T22:13:20Z"
    assert roads["last_verified_at"] == "2024-03-09T15:59:00Z"
    assert roads["health"] == "Collector overdue"
  end

  test "first load is distinct from failure and completion clears its start" do
    now = System.system_time(:second)

    during = %{
      "checked_at" => now,
      "running_since" => now - 10,
      "updated_at" => nil,
      "refresh_ok" => false
    }

    assert report(%{roads: during}).status == 204
    roads = fn -> snapshot()["data"]["tools"]["routing"]["datasets"]["roads"] end
    assert roads.()["health"] == "Updating"
    assert report(%{roads: Map.delete(during, "running_since")}).status == 204
    assert roads.()["health"] == "Failed"
    assert is_nil(roads.()["running_since"])
    assert report(%{roads: %{@report | "checked_at" => now, "updated_at" => now}}).status == 204
    assert roads.()["health"] == "Healthy"
  end

  test "foreign, malformed and future measurements cannot acknowledge a revision" do
    for bad <- [
          nil,
          [],
          %{places: @report},
          %{roads: Map.put(@report, "extra", "text")},
          %{roads: %{@report | "updated_at" => nil}},
          %{roads: %{@report | "checked_at" => 99_999_999_999}},
          %{roads: %{@report | "refresh_ok" => "true"}}
        ] do
      assert report(bad).status == 422
    end

    assert snapshot()["data"]["tools"]["routing"]["datasets"]["roads"]["sync_status"] ==
             "Awaiting first sync"

    assert report(%{roads: %{@report | "updated_at" => nil, "refresh_ok" => false}}).status == 204
    roads = snapshot()["data"]["tools"]["routing"]["datasets"]["roads"]
    assert roads["refresh_ok"] == false
    assert roads["last_updated_at"] == nil
    assert roads["last_checked_at"]
  end

  test "a version change survives repeated syncs, stale reports and collector failures" do
    roads = fn -> snapshot()["data"]["tools"]["routing"]["datasets"]["roads"] end
    assert report(%{roads: @report}).status == 204
    assert is_nil(roads.()["last_change_observed_at"])
    next = %{@report | "updated_at" => 1_705_000_000, "checked_at" => 1_710_000_060}
    assert report(%{roads: next}).status == 204

    assert report(%{
             roads: %{
               @report
               | "updated_at" => nil,
                 "checked_at" => 1_710_000_120,
                 "refresh_ok" => false
             }
           }).status == 204

    assert report(%{roads: @report}).status == 204
    assert report(%{}).status == 204
    assert roads.()["refresh_ok"] == false
    assert roads.()["last_change_observed_at"] == "2024-03-09T16:01:00Z"

    assert roads.()["last_updated_at"] ==
             DateTime.to_iso8601(DateTime.from_unix!(next["updated_at"]))

    assert report(%{roads: %{next | "checked_at" => 1_710_000_180}}).status == 204
    assert roads.()["last_change_observed_at"] == "2024-03-09T16:01:00Z"
    assert roads.()["refresh_ok"]
  end

  test "a concurrent acknowledgement cannot overwrite a newer collector report" do
    assert report(%{roads: @report}).status == 204
    key = "geodata.applied.private-node"
    old = Atlas.Settings.get(key) |> Jason.decode!()
    latest = put_in(old, ["datasets", "roads", "checked_at"], 1_710_000_120)
    handler = make_ref()
    on_exit(fn -> :telemetry.detach(handler) end)

    :ok =
      :telemetry.attach(
        handler,
        [:atlas, :repo, :query],
        &__MODULE__.interleave/4,
        {handler, key, latest, self()}
      )

    assert report(%{rail: @report}).status == 409
    assert_received :concurrent_ack
    assert report(%{rail: @report}).status == 204

    datasets = snapshot()["data"]["tools"]["routing"]["datasets"]
    assert datasets["roads"]["last_checked_at"] == "2024-03-09T16:02:00Z"
    assert datasets["rail"]["last_checked_at"] == "2024-03-09T16:00:00Z"
  end

  def interleave(_, _, meta, {handler, key, latest, owner}) do
    if self() == owner and meta.params == [key] and String.starts_with?(meta.query, "SELECT") do
      :telemetry.detach(handler)
      Atlas.Settings.set(key, Jason.encode!(latest))
      send(owner, :concurrent_ack)
    end
  end

  test "local timetable downloads omit credentials, URLs and failure details" do
    Atlas.Settings.set("transit_backend", "motis")
    Atlas.Settings.set("transit_sources_auto_update", "true")

    Atlas.Settings.set(
      "transit_sources",
      Jason.encode!([
        %{id: "bus", enabled: true, url: "private-url", header_value: "private-key"}
      ])
    )

    Atlas.Settings.set(
      "transit_source_status",
      Jason.encode!(%{bus: %{downloaded_at: "2024-02-01T04:00:00Z", error: "private-error"}})
    )

    body = snapshot()
    local = body["data"]["tools"]["motis"]["local_transit"]
    assert local["enabled"] and local["cron"] == "0 3 * * *"
    assert local["feeds"]["bus"]["last_updated_at"] == "2024-02-01T04:00:00Z"
    refute Jason.encode!(body) =~ "private-"
  end

  test "image settings survive missing or malformed external policy" do
    File.write!(System.fetch_env!("ATLAS_GEODATA_POLICY"), "broken")
    assert snapshot()["data"]["policy"] == "unavailable"
    System.delete_env("ATLAS_GEODATA_POLICY")
    data = snapshot()["data"]
    assert data["policy"] == "disabled"
    assert data["tools"]["routing"]["datasets"] == %{}
    assert data["tools"]["routing"]["image"]["enabled"]
  end

  test "the published spec includes the response schema" do
    spec = get(build_conn(), ~p"/api/v1/openapi.json") |> json_response(200)
    response = spec["paths"]["/api/v1/auto-updates"]["get"]["responses"]["200"]

    assert response["content"]["application/json"]["schema"]["$ref"] ==
             "#/components/schemas/AutoUpdatesResponse"

    tool =
      spec["components"]["schemas"]["AutoUpdatesResponse"]["properties"]["data"]["properties"][
        "tools"
      ]["additionalProperties"]

    assert tool["properties"]["datasets"]["additionalProperties"]["properties"]["last_updated_at"][
             "format"
           ] == "date-time"
  end
end
