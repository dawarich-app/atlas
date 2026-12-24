defmodule Atlas.Control.GeodataSchedules do
  @moduledoc """
  Desired schedules for external geodata workers. Local policy defines job
  identities, clocks and supported frequencies. Only timing is editable.
  """
  alias Atlas.{Repo, Settings}
  alias Atlas.Settings.Setting
  import Ecto.Query

  @week ~w(Mon Tue Wed Thu Fri Sat Sun)
  @kinds ~w(daily weekly first_weekday monthly)
  def enabled?, do: System.get_env("ATLAS_GEODATA_POLICY", "") != ""

  def catalog do
    case file("ATLAS_GEODATA_POLICY") do
      {:ok, %{"datasets" => data}} when is_map(data) ->
        entries = Enum.flat_map(data, &entries/1)
        jobs = Map.new(entries, &{&1.id, &1})

        if map_size(jobs) > 0 and length(entries) == map_size(jobs) and
             Enum.all?(entries, &valid_job?/1) do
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

  defp entries({name, %{"host" => host, "publication" => note, "schedule" => schedule}}) do
    if schedule == "continuous" do
      [%{id: name, host: host, note: note, label: name, kinds: [], timing: nil}]
    else
      true = is_map(schedule) and map_size(schedule) > 0

      for {id, spec} <- schedule do
        %{
          id: id,
          host: host,
          note: note,
          label: spec["label"],
          kinds: spec["kinds"],
          zone: spec["zone"],
          default: spec["default"],
          timing: Settings.get(key(id), Jason.encode!(spec["default"])) |> Jason.decode!()
        }
      end
    end
  end

  defp key(id), do: "geodata.schedule." <> id
  defp ack_key(host), do: "geodata.applied." <> host

  defp valid_job?(job) do
    Enum.all?([job.id, job.host], &Regex.match?(~r/\A[a-z0-9][a-z0-9._-]{0,62}\z/, &1)) and
      is_binary(job.note) and is_binary(job.label) and valid_timing?(job)
  end

  defp valid_timing?(%{timing: nil, kinds: []} = job), do: not Map.has_key?(job, :default)

  defp valid_timing?(job) do
    job.zone in ["UTC", "Europe/Berlin"] and is_list(job.kinds) and
      Enum.all?(job.kinds, &(&1 in @kinds)) and
      valid?(job.default, job.kinds) and valid?(job.timing, job.kinds)
  end

  def days("daily"), do: [""]
  def days("monthly"), do: Enum.map(1..24, &to_string/1)
  def days(kind) when kind in ["weekly", "first_weekday"], do: @week
  def days(_), do: []

  defp valid?(%{"kind" => kind, "at" => at, "day" => day} = timing, kinds) do
    map_size(timing) == 3 and kind in kinds and day in days(kind) and
      is_binary(at) and Regex.match?(~r/\A(?:[01]\d|2[0-3]):[0-5]\d\z/, at)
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
  defp persist(key, old, timing) do
    value = Jason.encode!(timing)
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

  def acknowledge(host, revision) do
    Settings.set(
      ack_key(host),
      Jason.encode!(%{revision: revision, seen: System.system_time(:second)})
    )
  end

  def status(jobs, host) do
    ack = Settings.get(ack_key(host), "{}") |> Jason.decode!()

    cond do
      is_nil(ack["seen"]) -> "Awaiting first sync"
      System.system_time(:second) - ack["seen"] > 600 -> "Sync overdue"
      ack["revision"] != plan(jobs, host).revision -> "Pending sync"
      true -> "Applied"
    end
  end
end
