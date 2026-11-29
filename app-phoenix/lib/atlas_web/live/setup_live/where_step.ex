defmodule AtlasWeb.SetupLive.WhereStep do
  @moduledoc "Setup step 1: choose regions."
  use AtlasWeb, :html

  import AtlasWeb.SetupLive.Components

  alias Atlas.Control.{RegionCatalog, RegionTree}

  @default_regions ~w(berlin germany gf:france bbbike:london)

  attr :draft, :map, required: true
  attr :regions, :list, required: true
  attr :query, :string, required: true
  attr :notice, :string, default: nil
  attr :error, :string, default: nil

  def render(assigns) do
    picked = selected(assigns.draft["regions"], assigns.regions)

    assigns =
      assign(assigns, selected: picked, visible: visible(assigns.regions, assigns.query, picked))

    assigns =
      assign(assigns, covered: covered(assigns.visible, assigns.selected, assigns.regions))

    ~H"""
    <section class="rounded-2xl bg-base-100 p-5 shadow-sm sm:p-8">
      <.title>Where will you use Atlas?</.title>
      <form phx-change="region_search" phx-submit="region_search" class="mt-5">
        <.input
          type="search"
          id="setup-region-search"
          name="query"
          label="Find a region"
          value={@query}
          placeholder="Search a city, region or country"
          class="w-full input [&::-webkit-search-cancel-button]:appearance-none"
          phx-debounce="150"
        />
      </form>
      <%!-- Fixed height: typing or finding nothing never resizes the card. --%>
      <div
        id="setup-region-list"
        class="mt-2 h-72 overflow-y-auto rounded-xl border border-base-300"
      >
        <p :if={@visible == []} class="p-4 text-base-content/70">
          No matches. Try a country or a nearby city.
        </p>
        <button
          :for={r <- @visible}
          phx-click="region"
          phx-value-name={r.name}
          aria-pressed={to_string(r.name in @draft["regions"])}
          disabled={r.name in Map.keys(@covered)}
          class={[
            "flex w-full items-center justify-between gap-3 border-b border-base-200 p-3 text-left last:border-b-0 hover:bg-base-200 disabled:cursor-default disabled:hover:bg-transparent",
            r.name in @draft["regions"] && "bg-primary/10 font-semibold text-primary"
          ]}
        >
          <span class="min-w-0">{r.label}</span>
          <span class="shrink-0 text-xs text-base-content/60">
            {if by = @covered[r.name],
              do: "Included in #{short(by)}",
              else: RegionCatalog.size_label(r)}
          </span>
        </button>
      </div>
      <.error_line error={@error} />
      <%!-- Picks sit here, below the list, so choosing one never shifts the search. --%>
      <footer class="mt-6 flex items-start justify-between gap-3">
        <div class="min-w-0 flex-1">
          <span :if={@selected == []} class="text-sm leading-10 text-base-content/60">
            Smaller regions install faster.
          </span>
          <div :if={@selected != []} class="flex flex-wrap gap-2" aria-label="Selected regions">
            <button
              :for={r <- @selected}
              phx-click="region"
              phx-value-name={r.name}
              class="btn btn-primary btn-sm gap-1.5"
              aria-label={"Remove #{r.label}"}
            >
              {r.label}{icon("x", class: "size-3.5 opacity-80")}
            </button>
          </div>
          <p role="status" class="text-sm text-base-content/70 empty:hidden mt-2">{@notice}</p>
        </div>
        <button phx-click="next" class="btn btn-primary shrink-0">Continue</button>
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

  @doc "What to announce when picking `name` absorbed regions inside it."
  def absorbed_notice(before, picks, name, catalog) do
    absorbed = before -- picks

    if absorbed != [] and name in picks,
      do:
        "#{place_names(selected([name], catalog))} includes #{place_names(selected(absorbed, catalog))}."
  end

  # Without a search: the chosen regions first, then the defaults.
  defp visible(regions, query, picked) do
    case String.downcase(String.trim(query)) do
      "" ->
        defaults =
          regions |> Enum.filter(&(&1.name in @default_regions)) |> Enum.sort_by(& &1.label)

        Enum.uniq_by(picked ++ defaults, & &1.name)

      query ->
        regions
        |> Enum.filter(&String.contains?(String.downcase(&1.label <> " " <> &1.name), query))
        |> Enum.sort_by(& &1.label)
        |> Enum.take(40)
    end
  end
end
