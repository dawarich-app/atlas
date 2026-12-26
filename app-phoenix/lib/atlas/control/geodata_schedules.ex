defmodule Atlas.Control.GeodataSchedules do
  @moduledoc """
  Desired schedules for external geodata workers. Local policy defines job
  identities, clocks and supported frequencies. Only timing is editable.
  """
  alias Atlas.{Repo, Settings}
  alias Atlas.Settings.Setting
  import Ecto.Query

  @week ~w(Mon Tue Wed Thu Fri Sat Sun)
  @kinds ~w(hourly daily weekly first_weekday monthly)
  def enabled?, do: System.get_env("ATLAS_GEODATA_POLICY", "") != ""

  def catalog do
    case file("ATLAS_GEODATA_POLICY") do
      {:ok, %{"datasets" => data}} when is_map(data) ->
        entries = Enum.flat_map(data, &entries/1)
        jobs = Map.new(entries, &{&1.id, &1})

        if map_size(jobs) > 0 and length(entries) == map_size(jobs) and
             Enum.all?(entries, &valid_job?/1) and Enum.all?(entries, &valid_link?(&1, jobs)) do
          {:ok, jobs}
        else
          :error
        end

      _ ->
        :error
    end
  rescue
    _ -> :error
  end

  defp file(key) do
    with {:ok, path} <- System.fetch_env(key),
         {:ok, body} <- File.read(path),
         do: Jason.decode(body)
  end

  defp entries({name, %{"host" => host, "publication" => note, "schedule" => schedule} = spec}) do
    dataset = %{
      dataset: name,
      shared_with: nil,
      host: host,
      note: note,
      tool: Map.get(spec, "tool", name),
      publication_mode: spec["publication_mode"],
      max_age_seconds: spec["max_age_seconds"],
      max_verify_seconds: spec["max_verify_seconds"]
    }

    scheduled_entries(dataset, schedule)
  end

  defp scheduled_entries(dataset, "continuous") do
    [Map.merge(dataset, %{id: dataset.dataset, label: dataset.dataset, kinds: [], timing: nil})]
  end

  defp scheduled_entries(dataset, %{"shared_with" => owner, "label" => label} = schedule)
       when map_size(schedule) == 2 and is_binary(owner) do
    [
      Map.merge(dataset, %{
        id: dataset.dataset,
        label: label,
        kinds: [],
        timing: nil,
        shared_with: owner
      })
    ]
  end

  defp scheduled_entries(dataset, schedule) when is_map(schedule) and map_size(schedule) > 0 do
    for {id, job} <- schedule do
      Map.merge(dataset, %{
        id: id,
        label: job["label"],
        kinds: job["kinds"],
        zone: job["zone"],
        default: job["default"],
        timing: Settings.get(key(id), Jason.encode!(job["default"])) |> Jason.decode!()
      })
    end
  end

  defp valid_link?(%{shared_with: nil}, _jobs), do: true

  defp valid_link?(%{shared_with: owner, host: host, tool: tool}, jobs) do
    match?(%{host: ^host, tool: ^tool, timing: timing} when is_map(timing), jobs[owner])
  end

  defp key(id), do: "geodata.schedule." <> id
  defp ack_key(host), do: "geodata.applied." <> host

  defp valid_job?(job) do
    job.publication_mode in [nil, "manual", "automatic"] and
      valid_limit?(job.max_verify_seconds) and valid_limit?(job.max_age_seconds) and
      Enum.all?(
        [job.id, job.host, job.dataset, job.tool],
        &Regex.match?(~r/\A[a-z0-9][a-z0-9._-]{0,62}\z/, &1)
      ) and
      is_binary(job.note) and is_binary(job.label) and valid_timing?(job)
  end

  defp valid_limit?(nil), do: true
  defp valid_limit?(seconds), do: is_integer(seconds) and seconds > 0

  defp valid_timing?(%{timing: nil, kinds: []} = job), do: not Map.has_key?(job, :default)

  defp valid_timing?(job) do
    job.zone in ["UTC", "Europe/Berlin"] and is_list(job.kinds) and
      Enum.all?(job.kinds, &(&1 in @kinds)) and
      valid?(job.default, job.kinds) and valid?(job.timing, job.kinds)
  end

  def days(kind) when kind in ["hourly", "daily"], do: [""]
  def days("monthly"), do: Enum.map(1..24, &to_string/1)
  def days(kind) when kind in ["weekly", "first_weekday"], do: @week
  def days(_), do: []

  defp valid?(%{"kind" => kind, "at" => at, "day" => day} = timing, kinds) do
    map_size(timing) == 3 and kind in kinds and day in days(kind) and
      is_binary(at) and (kind != "hourly" or String.starts_with?(at, "00:")) and
      Regex.match?(~r/\A(?:[01]\d|2[0-3]):[0-5]\d\z/, at)
  end

  defp valid?(_, _), do: false

  def revision(value) do
    :crypto.hash(:sha256, :erlang.term_to_binary(value, [:deterministic]))
    |> Base.encode16(case: :lower)
  end

  def save(id, previous, timing) do
    with {:ok, jobs} <- catalog(),
         %{timing: old} = job when is_map(old) <- jobs[id],
         true <- valid?(timing, job.kinds),
         true <- revision(old) == previous do
      persist(key(id), old, timing)
    else
      false -> :invalid
      _ -> :error
    end
  end

  # Compare the persisted value as well as the form revision. A stale browser
  # must not silently overwrite another operator's schedule.
  defp persist(key, old, new) do
    value = Jason.encode!(new)
    now = DateTime.utc_now() |> DateTime.truncate(:second)
    query = from s in Setting, where: s.key == ^key

    count =
      case Repo.one(query) do
        nil ->
          {n, _} =
            Repo.insert_all(
              Setting,
              [%{key: key, value: value, inserted_at: now, updated_at: now}],
              on_conflict: :nothing,
              conflict_target: :key
            )

          n

        row ->
          if Jason.decode!(row.value) == old do
            {n, _} =
              Repo.update_all(from(s in query, where: s.value == ^row.value),
                set: [value: value, updated_at: now]
              )

            n
          end
      end

    if count == 1, do: :ok, else: :invalid
  end

  def authenticate("Bearer " <> token) when byte_size(token) >= 32 do
    with {:ok, tokens} when is_map(tokens) <- file("ATLAS_GEODATA_TOKENS"),
         [host] <-
           for(
             {host, secret} <- tokens,
             is_binary(secret),
             Plug.Crypto.secure_compare(secret, token),
             do: host
           ) do
      {:ok, host}
    else
      _ -> :error
    end
  end

  def authenticate(_), do: :error

  def plan(jobs, host) do
    timers =
      for {id, job} <- jobs,
          job.host == host,
          job.timing != nil,
          into: %{},
          do: {id, Map.put(job.timing, "zone", job.zone)}

    %{host: host, jobs: timers, revision: revision({host, timers})}
  end

  def acknowledge(jobs, plan, datasets) do
    allowed = for {_, job} <- jobs, job.host == plan.host, do: job.dataset
    now = System.system_time(:second)

    if is_map(datasets) and
         Enum.all?(datasets, fn {name, report} ->
           name in allowed and valid_report?(report, now)
         end) do
      stored = read_ack(plan.host)
      previous = stored["datasets"] || %{}
      reports = Map.merge(Map.take(previous, allowed), datasets, &merge_report/3)
      ack = %{revision: plan.revision, seen: now, datasets: reports}

      case persist(ack_key(plan.host), stored, ack) do
        :ok -> :ok
        :invalid -> :conflict
      end
    else
      :invalid
    end
  end

  # Observing a change bounds the switch time. The first sighting of an
  # existing installation says nothing about when it was deployed.
  defp merge_report(_, old, new) do
    cond do
      new["checked_at"] < old["checked_at"] ->
        old

      is_nil(new["updated_at"]) ->
        old |> Map.delete("running_since") |> Map.merge(Map.drop(new, ["updated_at"]))

      old["updated_at"] == new["updated_at"] ->
        Map.merge(Map.delete(old, "running_since"), new)

      is_nil(old["updated_at"]) ->
        new

      true ->
        Map.put(new, "change_observed_at", new["checked_at"])
    end
  end

  defp read_ack(host), do: Settings.get(ack_key(host), "{}") |> Jason.decode!()

  defp valid_report?(
         %{"updated_at" => stamp, "checked_at" => check, "refresh_ok" => ok} = report,
         now
       ) do
    valid_verification?(Map.drop(report, ~w(updated_at checked_at refresh_ok)), check, now) and
      is_boolean(ok) and is_integer(check) and check in 1..(now + 300) and
      ((is_nil(stamp) and not ok) or
         (is_integer(stamp) and stamp in 1..(check + 300) and stamp <= now + 300))
  end

  defp valid_report?(_, _), do: false

  defp valid_verification?(extra, check, now) do
    Enum.all?(extra, fn {key, value} ->
      key in ["verified_at", "running_since"] and is_integer(value) and is_integer(check) and
        value > 0 and value <= min(check, now) + 300
    end)
  end

  def health(job, report, now \\ System.system_time(:second)) do
    cond do
      is_nil(report["checked_at"]) ->
        "Missing"

      now - report["checked_at"] > 600 ->
        "Collector overdue"

      is_integer(report["running_since"]) and now - report["running_since"] <= 72 * 3600 ->
        "Updating"

      report["refresh_ok"] != true ->
        "Failed"

      true ->
        freshness(job, report, now)
    end
  end

  defp freshness(job, report, now) do
    cond do
      is_integer(job[:max_verify_seconds]) and
          (is_nil(report["verified_at"]) or now - report["verified_at"] > job.max_verify_seconds) ->
        "Verification overdue"

      is_integer(job.max_age_seconds) and now - report["updated_at"] > job.max_age_seconds ->
        "Stale"

      true ->
        "Healthy"
    end
  end

  def status(jobs, host), do: confirmation(jobs, host).status

  def confirmation(jobs, host) do
    ack = read_ack(host)

    status =
      cond do
        is_nil(ack["seen"]) -> "Awaiting first sync"
        System.system_time(:second) - ack["seen"] > 600 -> "Sync overdue"
        ack["revision"] != plan(jobs, host).revision -> "Pending sync"
        true -> "Applied"
      end

    %{status: status, datasets: ack["datasets"] || %{}}
  end
end
