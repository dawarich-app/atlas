defmodule Atlas.Control.Seeder do
  @moduledoc """
  Boot-time seeding for the known upstream services.

  Idempotent on both layers:

    * `Repo.insert_all/3` uses `ON CONFLICT (name) DO NOTHING`, so re-running
      doesn't create duplicate rows.
    * `ServiceSupervisor.start_service/3` is wrapped to ignore the
      `{:already_started, pid}` race when a process for the same name is
      already registered.
  """

  alias Atlas.Control.Parsers
  alias Atlas.Control.{Service, ServiceSupervisor}
  alias Atlas.Repo
  import Ecto.Query

  @services [
    %{name: "nominatim", profile: "geocoding", parser: Parsers.Nominatim},
    %{name: "photon", profile: "geocoding", parser: Parsers.Photon},
    %{name: "placeholder", profile: "geocoding", parser: Parsers.Placeholder},
    %{name: "libpostal", profile: "geocoding", parser: Parsers.Libpostal},
    %{name: "valhalla", profile: "routing", parser: Parsers.Valhalla},
    %{name: "overpass", profile: "pois", parser: Parsers.Overpass},
    %{name: "otp", profile: "transit", parser: Parsers.OTP},
    %{name: "motis", profile: "transit", parser: Parsers.Motis},
    %{name: "whosonfirst", profile: "data-setup", parser: Parsers.Whosonfirst}
  ]

  @doc """
  Insert service rows (idempotent via `ON CONFLICT`), start a ServiceState
  per service, and reconcile each actor's desired state against the actual
  containers (an enabled service whose container is gone — compose down,
  redeploy — gets started again). Safe to call multiple times.
  """
  def seed_and_start! do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    services = known_services()

    rows =
      Enum.map(services, fn s ->
        %{name: s.name, profile: s.profile, inserted_at: now, updated_at: now}
      end)

    Repo.insert_all(Service, rows, on_conflict: :nothing, conflict_target: :name)

    other = if Atlas.Settings.transit_backend() == "otp", do: "motis", else: "otp"
    Repo.update_all(from(s in Service, where: s.name == ^other), set: [enabled: false])

    Enum.each(services, fn s ->
      case ServiceSupervisor.start_service(s.name, s.profile, s.parser) do
        {:ok, _pid} -> :ok
        {:error, {:already_started, _pid}} -> :ok
      end
    end)

    Enum.each(services, fn s -> Atlas.Control.ServiceState.reconcile(s.name) end)

    :ok
  end

  @doc "List the known service definitions."
  def known_services do
    if Atlas.Control.Nominatim.managed?(),
      do: @services,
      else: Enum.reject(@services, &(&1.name == "nominatim"))
  end
end
