defmodule AtlasWeb.Settings.PendingSummary do
  @moduledoc """
  Summary of the not-yet-applied region change: what will be downloaded, converted and restarted.
  """

  use Phoenix.Component

  alias Atlas.Control.{ApplyProjection, RegionCatalog}

  attr :nominatim_import, :boolean, default: false
  attr :enable, :list, required: true
  attr :disable, :list, required: true
  attr :region_names, :list, required: true
  attr :pending_services, :map, required: true
  attr :region_changed, :boolean, default: false
  attr :previous_region_names, :list, default: []
  attr :by_name, :map, default: %{}

  def pending_summary(assigns) do
    region_structs =
      assigns.region_names
      |> Enum.map(&Map.get(assigns.by_name, &1))
      |> Enum.reject(&is_nil/1)

    assigns =
      assigns
      |> assign(
        :region_labels,
        Enum.map(assigns.region_names, &region_label(&1, assigns.by_name))
      )
      |> assign(
        :previous_labels,
        Enum.map_join(assigns.previous_region_names, ", ", &region_label(&1, assigns.by_name))
      )
      |> assign(:extract_size, extract_size(region_structs))
      |> assign(:projection, build_projection(region_structs, assigns.pending_services))

    ~H"""
    <div class="mb-3 rounded-2xl border border-primary/25 bg-primary/[0.07] px-3.5 py-3">
      <div class="mb-2 text-xs font-bold text-primary">
        Pending changes
      </div>

      <div :if={@enable != []} class="mb-1.5 flex flex-wrap items-center gap-1.5">
        <span class="text-xs font-semibold text-base-content/60">
          enable
        </span>
        <span
          :for={name <- @enable}
          class="rounded-md bg-primary/15 px-1.5 py-0.5 text-xs font-semibold text-primary"
        >
          {name}
        </span>
      </div>

      <div :if={@disable != []} class="mb-1.5 flex flex-wrap items-center gap-1.5">
        <span class="text-xs font-semibold text-base-content/60">
          disable
        </span>
        <span
          :for={name <- @disable}
          class="rounded-md bg-base-content/10 px-1.5 py-0.5 text-xs font-semibold text-base-content/70"
        >
          {name}
        </span>
      </div>

      <p :if={@region_changed} class="mb-2 text-sm text-base-content/70">
        Regions: {if @previous_labels == "", do: "No selection", else: @previous_labels}
        → {if @region_labels == [], do: "No selection", else: Enum.join(@region_labels, ", ")}
      </p>
      <p :if={@region_changed and @region_labels == []} class="mb-2 text-sm text-base-content/70">
        Clears the selection. Existing datasets are kept.
      </p>
      <p :if={@nominatim_import} id="nominatim-import-warning" class="mt-2 text-sm">
        Nominatim will import {Enum.join(@region_labels, ", ")}<span :if={@extract_size}> (≈ {@extract_size} of source data)</span>.
        Changed data replaces the local database. Rebuilding can take hours and requires extra disk space and RAM.
        Nominatim is unavailable during the rebuild.
      </p>
      <div :if={not @nominatim_import and @region_labels != [] and @projection.total_disk_gb > 0} class="mt-1.5 border-t border-primary/15 pt-1.5 text-xs font-semibold tabular-nums text-primary">
        ≈ {@projection.total_disk_gb} GB · ~{@projection.first_boot_hours} h first boot
      </div>
    </div>
    """
  end

  defp extract_size(regions) do
    sizes = Enum.map(regions, &Map.get(&1, :pbf_bytes))

    if sizes != [] and Enum.all?(sizes, &is_integer/1),
      do: RegionCatalog.format_bytes(Enum.sum(sizes))
  end

  defp build_projection(region_structs, pending_services) do
    intents =
      Enum.map(pending_services, fn {name, enabled} -> %{name: name, enabled: enabled} end)

    ApplyProjection.summary(region_structs, intents)
  rescue
    _ -> %{total_disk_gb: 0.0, first_boot_hours: 0.0}
  end

  defp region_label(name, by_name) do
    case Map.get(by_name, name) do
      %{label: label} when is_binary(label) -> label
      _ -> name
    end
  end
end
