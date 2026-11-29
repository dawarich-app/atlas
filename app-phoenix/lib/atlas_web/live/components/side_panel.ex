defmodule AtlasWeb.SidePanel do
  @moduledoc """
  The icon-rail + tab body + attribution side panel rendered by
  `MapLive`. Pure function component — all state lives in the parent
  LiveView's assigns and is passed through here.
  """

  use Phoenix.Component

  import AtlasWeb.IconHelpers

  attr :active_tab, :string, required: true
  attr :search_query, :string, required: true
  attr :search_results, :list, required: true
  attr :selected_place, :any, default: false
  attr :search_city, :string, default: ""
  attr :search_issues, :list, default: []
  attr :route_options_open, :boolean, default: false
  attr :route_form_open, :boolean, default: true
  attr :route_departure, :string, default: ""
  attr :search_loading, :boolean, default: false
  attr :search_complete, :boolean, default: false
  attr :search_count, :integer, default: 0
  attr :search_status, :string, default: "ok"
  attr :search_active, :integer, default: -1
  attr :search_searched, :boolean, default: false
  attr :directions, :any, required: true
  attr :mode, :string, required: true
  attr :route_from, :string, default: ""
  attr :route_to, :string, default: ""
  attr :route_endpoints, :map, default: %{}
  attr :route_focus, :string, default: nil
  attr :route_options, :map, default: %{}
  attr :categories, :list, default: []
  attr :scope, :string, default: "all"
  attr :area_changed, :boolean, default: false
  attr :viewport_ready, :boolean, default: false
  attr :search_service, :string, default: "photon"
  attr :tiles_url, :string, required: true
  attr :theme, :string, required: true
  attr :service_status, :map, required: true
  attr :transit_backend, :string, default: "motis"
  attr :transit_switching, :string, default: nil
  attr :pending_services, :map, default: %{}
  attr :tiles_download, :any, default: nil
  attr :local_archives, :list, default: []
  attr :timeline, :any, default: nil
  attr :basemap_confirm, :any, default: nil

  def side_panel(assigns) do
    ~H"""
    <aside id="atlas-side-panel" class="flex flex-col flex-none min-h-0 h-1/2 w-full md:h-auto md:w-auto">
      <div class="apo-brand px-2.5 py-3 flex items-center gap-2.5 flex-shrink-0">
        <span class="w-2.5 h-2.5 rounded-full bg-primary shadow-sm flex-shrink-0"></span>
        <span class="apo-brand-text font-display font-semibold text-[15px] leading-none tracking-tight whitespace-nowrap text-base-content">
          Dawarich Atlas
        </span>
      </div>

      <div class="flex flex-1 min-h-0">
        <nav class="flex flex-col gap-1 p-1.5 flex-shrink-0">
          <.tab_button active={@active_tab} tab="search" icon="search" label="Search" />
          <.tab_button active={@active_tab} tab="route" icon="route" label="Directions" />
          <.tab_button active={@active_tab} tab="settings" icon="settings" label="Settings" />
          <div class="flex-1"></div>
          <button
            type="button"
            class="btn btn-square btn-sm btn-ghost"
            aria-label="Toggle light/dark"
            title="Toggle light/dark"
            onclick="window.atlasToggleTheme()"
          >
            {icon("moon", class: "w-4 h-4")}
          </button>
        </nav>

        <div id="atlas-panel-content" class="flex-1 min-w-0 md:flex-none md:w-[380px] flex flex-col overflow-y-auto">
          <div class={tab_visible_class(@active_tab, "search")}>
            <AtlasWeb.SearchCard.search_card
              id="search-card"
              query={@search_query}
              selected_place={@selected_place}
              city={@search_city}
              issues={@search_issues}
              results={@search_results}
              loading={@search_loading}
              complete={@search_complete}
              count={@search_count}
              status={@search_status}
              service={@search_service}
              snapshot={@service_status[@search_service]}
              categories={@categories}
              scope={@scope}
              area_changed={@area_changed}
              viewport_ready={@viewport_ready}
              active={@search_active}
              searched={@search_searched}
            />
          </div>
          <div class={tab_visible_class(@active_tab, "route")}>
            <AtlasWeb.DirectionsCard.directions_card
              id="directions-card"
              service_status={@service_status}
              transit_backend={@transit_backend}
              transit_switching={@transit_switching}
              directions={@directions}
              mode={@mode}
              route_endpoints={@route_endpoints}
              route_focus={@route_focus}
              route_from={@route_from}
              route_to={@route_to}
              route_options={@route_options}
              options_open={@route_options_open}
              form_open={@route_form_open}
              departure={@route_departure}
            />
          </div>
          <div class={tab_visible_class(@active_tab, "settings")}>
            <.live_component
              module={AtlasWeb.SettingsPanel}
              id="settings-panel"
              tiles_url={@tiles_url}
              theme={@theme}
              service_status={@service_status}
              pending_services={@pending_services}
              transit_switching={@transit_switching}
              tiles_download={@tiles_download}
              local_archives={@local_archives}
              timeline={@timeline}
              basemap_confirm={@basemap_confirm}
            />
          </div>
        </div>
      </div>

      <div class="apo-brand-text hidden md:flex items-center px-2.5 py-2 text-[11px] leading-none text-base-content/50 flex-shrink-0">
        <span>
          Made by
          <a
            href="https://dawarich.app?utm_source=atlas-map&utm_medium=referral&utm_campaign=atlas-map"
            target="_blank"
            rel="noopener noreferrer"
            class="font-medium text-base-content/70 hover:text-primary transition-colors"
          >
            Dawarich
          </a>
          people
        </span>
        <a
          href="https://github.com/dawarich-app/atlas/releases"
          target="_blank"
          rel="noopener noreferrer"
          class="ml-auto font-mono text-[10.5px] text-base-content/50 transition-colors hover:text-primary"
          data-role="app-version"
        >
          {Atlas.Version.display()}
        </a>
      </div>
    </aside>
    """
  end

  attr :active, :string, required: true
  attr :tab, :string, required: true
  attr :icon, :string, required: true
  attr :label, :string, required: true

  defp tab_button(assigns) do
    ~H"""
    <button
      type="button"
      class={"btn btn-square btn-sm " <> tab_class(@active, @tab)}
      phx-click="select_tab"
      phx-value-tab={@tab}
      aria-label={@label}
      title={@label}
    >
      {icon(@icon, class: "w-5 h-5")}
    </button>
    """
  end

  defp tab_class(active, tab) when active == tab, do: "btn-primary"
  defp tab_class(_active, _tab), do: "btn-ghost"

  defp tab_visible_class(active, tab) when active == tab, do: "flex-1 min-h-0"
  defp tab_visible_class(_active, _tab), do: "hidden flex-1 min-h-0"
end
