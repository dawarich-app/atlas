defmodule AtlasWeb.SetupLive.InstallStep do
  @moduledoc "Setup step 3: installation progress."
  use AtlasWeb, :html

  import AtlasWeb.SetupLive.Components

  alias Atlas.Control.Onboarding

  attr :draft, :map, required: true
  attr :regions, :list, required: true
  attr :job, :map, default: nil
  attr :statuses, :map, required: true
  attr :timeline, :any, default: nil
  attr :installation_details_open, :boolean, required: true
  attr :error, :string, default: nil

  def render(assigns) do
    draft = (assigns.job && assigns.job["draft"]) || assigns.draft
    status = assigns.job && assigns.job["status"]

    picked = selected(draft["regions"], assigns.regions)

    assigns =
      assign(assigns,
        services: Onboarding.services(draft),
        status: status,
        place: place_names(picked),
        map: map_path(view(picked), %{}),
        tries: tries(draft["capabilities"], picked, assigns.statuses),
        ready: status == "complete" and all_ready?(Onboarding.services(draft), assigns.statuses)
      )

    ~H"""
    <section class="rounded-2xl bg-base-100 p-5 shadow-sm sm:p-8" aria-live="polite">
      <.title>{title(@status, @ready, @place)}</.title>
      <p :if={@status != "complete"} class="mt-2 text-base-content/65">
        You can close this page — setup keeps going.
      </p>
      <nav :if={@status == "complete" and @tries != []} aria-label="Try it" class="mt-5">
        <p class="text-sm font-semibold text-base-content/70">Try it in {@place}</p>
        <ul class="mt-2 flex flex-wrap gap-2">
          <li :for={{label, icon_name, path} <- @tries}>
            <.link navigate={path} class="btn btn-outline btn-sm gap-2">
              {icon(icon_name, class: "size-4")}{label}
            </.link>
          </li>
        </ul>
      </nav>
      <p :if={@job && @job["error"]} role="alert" class="mt-4 rounded-lg bg-error/10 p-3 text-sm text-error break-words">
        {@job["error"]}
      </p>
      <div class="mt-5 divide-y divide-base-200 rounded-xl bg-base-200/50 px-4">
        <div :for={name <- @services} data-role="service" class="py-3">
          <div class="flex flex-wrap items-center justify-between gap-3">
            <span class="font-semibold">{service_label(name)}</span>
            <span class={[
              "flex items-center gap-2 text-sm",
              ready?(@statuses[name]) && "font-semibold text-success"
            ]}>
              <progress
                :if={progress?(@statuses[name])}
                class="progress progress-primary w-24"
                max="1"
                value={@statuses[name].progress}
                aria-label={service_label(name) <> " progress"}
              ></progress>
              {if ready?(@statuses[name]), do: icon("check", class: "size-4")}
              {service_state(@statuses[name])}
            </span>
          </div>
          <p :if={@statuses[name] && @statuses[name].last_error} class="mt-2 break-words text-sm text-error">
            {@statuses[name].last_error}
          </p>
          <button
            :if={@status in ~w(waiting complete) and retryable?(@statuses[name])}
            phx-click="retry_service"
            phx-value-name={name}
            class="btn btn-outline btn-sm mt-2"
          >
            Retry
          </button>
        </div>
      </div>
      <section
        :if={@timeline && @job && @timeline.job_id == @job["id"]}
        id="installation-details"
        class="mt-4"
      >
        <button
          id="installation-details-toggle"
          type="button"
          phx-click="toggle_installation_details"
          aria-expanded={to_string(@installation_details_open)}
          aria-controls="installation-details-content"
          class="flex items-center gap-2 text-sm font-semibold text-base-content/70"
        >
          <span aria-hidden="true">{if @installation_details_open, do: "▾", else: "▸"}</span>
          Show details
        </button>
        <div id="installation-details-content" hidden={!@installation_details_open} class="mt-3">
          <AtlasWeb.Components.ApplyTimelineComponent.timeline timeline={@timeline} />
        </div>
      </section>
      <.error_line error={@error} />
      <footer class="mt-6 flex flex-wrap items-center justify-between gap-3">
        <.back :if={@status in ~w(failed complete)} />
        <span :if={@status not in ~w(failed complete)}></span>
        <div class="flex flex-wrap gap-3">
          <button
            :if={@status == "failed"}
            phx-click="install"
            phx-disable-with="Starting…"
            class="btn btn-outline"
          >
            Try again
          </button>
          <.link :if={@status == "complete"} navigate={@map} class="btn btn-primary">Open map</.link>
          <button :if={@status != "complete"} phx-click="skip" class="btn btn-primary">
            Open map
          </button>
        </div>
      </footer>
    </section>
    """
  end

  defp service_label("photon"), do: "Address search"
  defp service_label("valhalla"), do: "Street routes"
  defp service_label("overpass"), do: "Places nearby"
  defp service_label(_), do: "Public transport"

  defp service_state(nil), do: "Waiting"
  defp service_state(%{ready?: true, enabled?: true}), do: "Ready"
  defp service_state(%{enabled?: false}), do: "Waiting"

  defp service_state(%{phase: phase}) when is_binary(phase) and phase != "",
    do: phase_label(phase)

  defp service_state(%{status: status}), do: status |> to_string() |> String.capitalize()

  @doc "A service phase in words. The log can say ready before health checks pass."
  def phase_label("ready"), do: "Starting"
  def phase_label(phase), do: phase |> String.replace(~w(- _), " ") |> String.capitalize()

  defp title("complete", true, _place), do: "Atlas is ready"
  defp title("complete", false, _place), do: "Almost ready"
  defp title(_status, _ready, place), do: "Setting up #{place}"

  @doc "True when every service answers; a service with no snapshot yet does not hold this up."
  def all_ready?(services, statuses),
    do: Enum.all?(services, &(statuses[&1] == nil or ready?(statuses[&1])))

  @doc """
  One thing to try per installed feature whose service already answers, opened
  on the installed region.
  """
  def tries(capabilities, picked, statuses) do
    view = view(picked)
    first = List.first(picked)

    [
      {"search", "Find an address", "search", in_region(view, %{"q" => first && short(first)})},
      {"routing", "Plan a route", "route", %{"panel" => "route"}},
      {"transit", "Trip by train or bus", "train-front",
       %{"panel" => "route", "mode" => "transit"}},
      {"places", "Cafés nearby", "coffee", cafes(view)}
    ]
    |> Enum.filter(fn {capability, _, _, _} ->
      capability in capabilities and answers?(capability, statuses)
    end)
    |> Enum.map(fn {_, label, icon, params} -> {label, icon, map_path(view, params)} end)
  end

  @services %{
    "search" => ~w(photon),
    "routing" => ~w(valhalla),
    "places" => ~w(overpass),
    "transit" => ~w(motis otp)
  }

  # Unknown everywhere (no snapshot yet) still offers it; otherwise one must be ready.
  defp answers?(capability, statuses) do
    known = @services[capability] |> Enum.map(&statuses[&1]) |> Enum.reject(&is_nil/1)
    known == [] or Enum.any?(known, &ready?/1)
  end

  # Address search covers the COUNTRY_CODE country, which may differ from the
  # region; keep the first try inside the region the user just installed.
  defp in_region(nil, params), do: params

  defp in_region(view, params),
    do: Map.merge(params, %{"scope" => "area", "bbox" => Enum.join(view, ",")})

  # ponytail: cafés around the region's centre; a country's centre can be rural.
  defp cafes(nil), do: %{"categories" => "cafe"}

  defp cafes([w, s, e, n]) do
    {x, y} = {(w + e) / 2, (s + n) / 2}
    box = Enum.map_join([x - 0.02, y - 0.015, x + 0.02, y + 0.015], ",", &Float.round(&1, 4))
    %{"categories" => "cafe", "scope" => "area", "bbox" => box}
  end

  defp view(picked) do
    case Enum.filter(Enum.map(picked, & &1.bbox), &is_list/1) do
      [] ->
        nil

      boxes ->
        boxes
        |> Enum.zip_with(& &1)
        |> then(fn [w, s, e, n] -> [Enum.min(w), Enum.min(s), Enum.max(e), Enum.max(n)] end)
    end
  end

  defp map_path(view, params) do
    params = if view, do: Map.put(params, "view", Enum.join(view, ",")), else: params
    query = params |> Enum.reject(fn {_, v} -> v in [nil, ""] end) |> URI.encode_query()
    if query == "", do: "/", else: "/?" <> query
  end

  defp ready?(status), do: match?(%{ready?: true, enabled?: true}, status)

  defp progress?(status),
    do: status != nil and is_number(status.progress) and not status.ready?

  defp retryable?(nil), do: true
  defp retryable?(s), do: s.status in [:error, :unhealthy, :stopped] or not s.enabled?
end
