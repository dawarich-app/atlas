defmodule AtlasWeb.Components.ApplyTimelineComponent do
  @moduledoc """
  Renders one `Atlas.Control.ApplyTimeline.Timeline` — the single markup
  shared by the settings drawer's region tab, the setup wizard and the
  `/admin/apply` page, so every surface shows identical apply progress detail.

  Tolerates `timeline: nil` (the server broadcasts `{:timeline, nil}` on boot
  and after a crash). Its **logs** button sends `open_logs`, which every host
  LiveView hands to `AtlasWeb.LogViewer`.
  """

  use AtlasWeb, :html

  alias Atlas.Control.ApplyTimeline
  alias Atlas.Control.RegionCatalog

  attr :timeline, :any, required: true

  def timeline(assigns) do
    ~H"""
    <div :if={@timeline} data-role="apply-timeline">
      <div class="flex items-center gap-2 text-sm font-semibold">
        <span :if={@timeline.status == :running} class="loading loading-spinner loading-xs"></span>
        {Enum.join(@timeline.regions, ", ")}
        <span class="text-base-content/55">
          · step {@timeline.current_step} of {length(@timeline.stages)}
        </span>
        <button
          type="button"
          phx-click="open_logs"
          phx-value-name="apply"
          class="ml-auto text-xs text-base-content/55 transition hover:text-base-content"
        >
          Logs
        </button>
        <button
          :if={@timeline.status != :running}
          type="button"
          phx-click="dismiss_timeline"
          class="text-base-content/45 transition hover:text-base-content"
          title="Dismiss"
          aria-label="Dismiss apply timeline"
        >
          {icon("x", class: "size-4")}
        </button>
      </div>

      <ol class="mt-2 space-y-1.5">
        <li :for={stage <- @timeline.stages} class="text-[13px]">
          <div class="flex items-center gap-2">
            <.state_mark state={stage.state} />
            <span class={stage_class(stage.state)}>{stage.label}</span>
            <span :if={stage.detail} class="text-base-content/55">{stage.detail}</span>
            <span :if={ApplyTimeline.percentage(stage.measure)} class="text-base-content/70">
              {ApplyTimeline.percentage(stage.measure)}%
            </span>
            <span :if={stage.error} class="text-error">{stage.error}</span>
          </div>

          <ul :if={stage.items != []} class="ml-5 mt-1 space-y-0.5">
            <li :for={item <- stage.items} class="flex flex-wrap items-center gap-x-2 text-xs text-base-content/70">
              <.state_mark state={item.state} />
              <span class="font-mono">{item.label}</span>
              <span :if={ApplyTimeline.percentage(item.measure)}>
                · {ApplyTimeline.percentage(item.measure)}%
              </span>
              <span :if={is_nil(ApplyTimeline.percentage(item.measure)) and item.measure}>
                · {RegionCatalog.format_bytes(item.measure.current)}
              </span>
              <div :if={item.source} class="w-full pl-6 font-mono text-[10.5px] text-base-content/45 [overflow-wrap:anywhere]">
                {item.source}
              </div>
            </li>
          </ul>
        </li>
      </ol>
    </div>
    """
  end

  attr :state, :atom, required: true

  defp state_mark(assigns) do
    ~H"""
    <span class="grid size-4 shrink-0 place-items-center" aria-hidden="true">
      <span :if={@state == :running} class="loading loading-spinner loading-xs"></span>
      {if @state == :done, do: icon("check", class: "size-3.5 text-success")}
      {if @state == :error, do: icon("x", class: "size-3.5 text-error")}
      <span :if={@state == :skipped} class="h-px w-2 bg-base-content/40"></span>
      <span :if={@state not in [:running, :done, :error, :skipped]} class="size-1.5 rounded-full bg-base-content/30"></span>
    </span>
    """
  end

  defp stage_class(:running), do: "font-semibold"
  defp stage_class(:error), do: "text-error"
  defp stage_class(:skipped), do: "text-base-content/40"
  defp stage_class(_state), do: ""
end
