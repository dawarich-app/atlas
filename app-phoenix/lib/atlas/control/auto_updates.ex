defmodule Atlas.Control.AutoUpdates do
  @moduledoc "Public, read-only snapshot of image pulls and active external data versions."
  alias Atlas.Control.{GeodataSchedules, Service, TransitSources}
  alias Atlas.{Repo, Settings}

  def summary do
    images = Map.new(Repo.all(Service), &{&1.name, image(&1)})
    {policy, datasets} = geodata()

    tools =
      Map.new(Map.keys(images) ++ Map.keys(datasets), fn name ->
        {name, %{image: images[name], datasets: Map.get(datasets, name, %{})}}
      end)

    %{policy: policy, tools: with_local_feeds(tools)}
  end

  defp with_local_feeds(tools) do
    if TransitSources.configured?() do
      backend = Settings.transit_backend()
      statuses = TransitSources.statuses()

      feeds =
        Map.new(TransitSources.all(), fn source ->
          id = source["id"]
          {id, %{enabled: source["enabled"], last_updated_at: statuses[id]["downloaded_at"]}}
        end)

      local = %{
        enabled: Settings.get("transit_sources_auto_update") == "true",
        cron: Application.fetch_env!(:atlas, :transit_refresh_cron),
        zone: "UTC",
        feeds: feeds
      }

      tool = Map.get(tools, backend, %{image: nil, datasets: %{}})
      Map.put(tools, backend, Map.put(tool, :local_transit, local))
    else
      tools
    end
  end

  defp image(service) do
    %{
      enabled: service.auto_update_enabled,
      cron: service.update_schedule_cron,
      zone: "UTC",
      last_updated_at: service.dataset_updated_at,
      last_checked_at: service.last_update_check_at,
      last_status: service.last_update_status
    }
  end

  defp geodata do
    case GeodataSchedules.catalog() do
      {:ok, jobs} -> {"configured", datasets(jobs)}
      :error -> {if(GeodataSchedules.enabled?(), do: "unavailable", else: "disabled"), %{}}
    end
  end

  defp datasets(jobs) do
    hosts = jobs |> Map.values() |> Enum.map(& &1.host) |> Enum.uniq()
    confirmations = Map.new(hosts, &{&1, GeodataSchedules.confirmation(jobs, &1)})

    jobs
    |> Map.values()
    |> Enum.group_by(& &1.tool)
    |> Map.new(fn {tool, entries} ->
      data =
        entries
        |> Enum.group_by(& &1.dataset)
        |> Map.new(fn {id, [first | _] = tasks} ->
          schedules = Enum.map(tasks, &Map.fetch!(jobs, &1.shared_with || &1.id))
          {id, dataset(first, schedules, confirmations[first.host])}
        end)

      {tool, data}
    end)
  end

  defp dataset(job, tasks, confirmation) do
    report = confirmation.datasets[job.dataset] || %{}

    %{
      publication_mode: job.publication_mode,
      max_age_seconds: job.max_age_seconds,
      max_verify_seconds: job.max_verify_seconds,
      schedules: Map.new(tasks, &{&1.id, timing(&1)}),
      sync_status: confirmation.status,
      health: GeodataSchedules.health(job, report),
      last_verified_at: timestamp(report["verified_at"]),
      running_since: timestamp(report["running_since"]),
      last_updated_at: timestamp(report["updated_at"]),
      last_change_observed_at: timestamp(report["change_observed_at"]),
      last_checked_at: timestamp(report["checked_at"]),
      refresh_ok: report["refresh_ok"]
    }
  end

  defp timing(%{timing: nil}), do: %{"kind" => "continuous"}
  defp timing(job), do: Map.put(job.timing, "zone", job.zone)
  defp timestamp(nil), do: nil
  defp timestamp(value), do: DateTime.from_unix!(value)
end
