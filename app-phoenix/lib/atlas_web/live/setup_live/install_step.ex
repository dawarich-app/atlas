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

    assigns =
      assign(assigns,
        services: Onboarding.services(draft),
        status: status,
        place: draft["regions"] |> selected(assigns.regions) |> place_names()
      )

    ~H"""
    <section class="rounded-2xl bg-base-100 p-5 shadow-sm sm:p-8" aria-live="polite">
      <.title>{if @status == "complete", do: "Atlas is ready", else: "Setting up #{@place}"}</.title>
      <p class="mt-2 text-base-content/65">
        {if @status == "complete",
          do: "Everything you picked is ready.",
          else: "You can close this page — setup keeps going."}
      </p>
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
          <button phx-click="skip" class="btn btn-primary">Open map</button>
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
  defp service_state(%{ready?: true, enabled?: true}), do: "✓ Ready"
  defp service_state(%{enabled?: false}), do: "Waiting"
  defp service_state(%{phase: phase}) when is_binary(phase) and phase != "", do: phase
  defp service_state(%{status: status}), do: status |> to_string() |> String.capitalize()

  defp ready?(status), do: match?(%{ready?: true, enabled?: true}, status)

  defp progress?(status),
    do: status != nil and is_number(status.progress) and not status.ready?

  defp retryable?(nil), do: true
  defp retryable?(s), do: s.status in [:error, :unhealthy, :stopped] or not s.enabled?
end
