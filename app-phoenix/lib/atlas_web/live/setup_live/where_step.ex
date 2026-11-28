defmodule AtlasWeb.SetupLive.WhereStep do
  @moduledoc "Setup step 1: choose regions."
  use AtlasWeb, :html

  import AtlasWeb.SetupLive.Components

  alias Atlas.Control.{RegionCatalog, RegionTree}

  @default_regions ~w(berlin germany gf:france bbbike:london)

  attr :draft, :map, required: true
  attr :regions, :list, required: true
  attr :query, :string, required: true
  attr :error, :string, default: nil

  def render(assigns) do
    assigns =
      assign(assigns,
        selected: selected(assigns.draft["regions"], assigns.regions),
        visible: visible(assigns.regions, assigns.query)
      )

    assigns =
      assign(assigns, covered: covered(assigns.visible, assigns.selected, assigns.regions))

    ~H"""
    <section class="rounded-2xl bg-base-100 p-5 shadow-sm sm:p-8">
      <.title>Where will you use Atlas?</.title>
      <div class="mt-5 flex flex-wrap gap-2" aria-label="Selected regions">
        <button
          :for={r <- @selected}
          phx-click="region"
          phx-value-name={r.name}
          class="btn btn-primary btn-sm"
          aria-label={"Remove #{r.label}"}
        >
          {r.label} ×
        </button>
      </div>
      <form phx-change="region_search" phx-submit="region_search" class="mt-3">
        <.input
          type="search"
          id="setup-region-search"
          name="query"
          label="Find a region"
          value={@query}
          placeholder="Search a city, region or country"
          phx-debounce="150"
        />
      </form>
      <p :if={@visible == []} class="py-4">No matches. Try a country or a nearby city.</p>
      <div :if={@visible != []} class="mt-2 max-h-80 overflow-y-auto rounded-xl border border-base-300">
        <button
          :for={r <- @visible}
          phx-click="region"
          phx-value-name={r.name}
          aria-pressed={to_string(r.name in @draft["regions"])}
          disabled={r.name in Map.keys(@covered)}
          class={[
            "flex w-full items-center justify-between gap-3 border-b border-base-200 p-3 text-left last:border-b-0 hover:bg-base-200 disabled:cursor-default disabled:hover:bg-transparent",
            r.name in @draft["regions"] && "bg-primary/5 font-semibold"
          ]}
        >
          <span class="min-w-0">{if r.name in @draft["regions"], do: "✓ "}{r.label}</span>
          <span class="shrink-0 text-xs text-base-content/60">
            {if by = @covered[r.name],
              do: "Included in #{short(by)}",
              else: RegionCatalog.size_label(r)}
          </span>
        </button>
      </div>
      <.error_line error={@error} />
      <footer class="mt-6 flex flex-wrap items-center justify-between gap-3">
        <span class="text-sm text-base-content/60">Smaller regions install faster.</span>
        <button phx-click="next" class="btn btn-primary">Continue</button>
      </footer>
    </section>
    """
  end

  # Visible rows that lie inside another selected region, mapped to that region.
  defp covered(visible, selected, catalog) do
    for r <- visible,
        by =
          Enum.find(
            selected,
            &(&1.name != r.name and RegionTree.within?(r.name, &1.name, catalog))
          ),
        into: %{},
        do: {r.name, by}
  end

  defp visible(regions, query) do
    query = String.downcase(String.trim(query))

    regions
    |> Enum.filter(fn r ->
      if query == "",
        do: r.name in @default_regions,
        else: String.contains?(String.downcase(r.label <> " " <> r.name), query)
    end)
    |> Enum.sort_by(& &1.label)
    |> Enum.take(40)
  end
end
