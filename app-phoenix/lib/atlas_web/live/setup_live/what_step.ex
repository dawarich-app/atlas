defmodule AtlasWeb.SetupLive.WhatStep do
  @moduledoc "Setup step 2: choose features and timetables, then install."
  use AtlasWeb, :html

  import AtlasWeb.SetupLive.Components

  alias Atlas.Control.{Preflight, RegionCatalog, TimetablePlan}

  @capabilities [
    {"search", "Search addresses", "Find streets and places by name."},
    {"routing", "Street routes", "Walk, cycle or drive."},
    {"places", "Places nearby", "Cafés, shops and more by category."},
    {"transit", "Public transport", "Trains, buses and walking."}
  ]

  attr :draft, :map, required: true
  attr :regions, :list, required: true
  attr :timetables, :list, required: true
  attr :timetable_form, :map, default: nil
  attr :checks, :list, required: true
  attr :checking, :boolean, required: true
  attr :error, :string, default: nil

  def render(assigns) do
    selected = selected(assigns.draft["regions"], assigns.regions)

    assigns =
      assign(assigns,
        capabilities: @capabilities,
        place: place_names(selected),
        transit?: "transit" in assigns.draft["capabilities"],
        ready?: assigns.checks != [] and Preflight.healthy?(assigns.checks),
        size: download_size(selected)
      )

    ~H"""
    <section class="rounded-2xl bg-base-100 p-5 shadow-sm sm:p-8">
      <.title>What do you need in {@place}?</.title>
      <div class="mt-5 grid gap-3 sm:grid-cols-2">
        <div
          :for={{name, label, line} <- @capabilities}
          class={[
            "rounded-xl border-2 transition-colors",
            if(name in @draft["capabilities"],
              do: "border-primary bg-primary/5",
              else: "border-base-300"
            )
          ]}
        >
          <button
            phx-click="capability"
            phx-value-name={name}
            aria-pressed={to_string(name in @draft["capabilities"])}
            class="flex w-full items-start justify-between gap-3 p-4 text-left"
          >
            <span class="min-w-0">
              <span class="block font-semibold">{label}</span>
              <span class="mt-1 block text-sm text-base-content/65">{line}</span>
            </span>
            <span
              aria-hidden="true"
              class={[
                "grid size-5 shrink-0 place-items-center rounded-md border-2 text-xs",
                if(name in @draft["capabilities"],
                  do: "border-primary bg-primary text-primary-content",
                  else: "border-base-300"
                )
              ]}
            >
              {if name in @draft["capabilities"], do: icon("check", class: "size-3.5")}
            </span>
          </button>
          <div
            :if={name == "transit" and @transit?}
            class="mx-4 mb-4 space-y-2 border-t border-dashed border-base-300 pt-3"
          >
            <.timetable
              :for={{region, status} <- @timetables}
              region={region}
              status={status}
              form={@timetable_form}
              catalog={@regions}
            />
          </div>
        </div>
      </div>

      <details class="mt-4 text-sm">
        <summary class="cursor-pointer font-semibold text-base-content/70">Advanced</summary>
        <form :if={@transit?} phx-change="backend" class="mt-3">
          <fieldset>
            <legend class="mb-2 font-semibold">Public transport engine</legend>
            <label
              :for={{value, title} <- [{"motis", "MOTIS"}, {"otp", "OpenTripPlanner"}]}
              class="mr-5 inline-flex items-center gap-2"
            >
              <input
                type="radio"
                name="backend"
                value={value}
                checked={@draft["backend"] == value}
                class="radio radio-primary radio-sm"
              />{title}
            </label>
          </fieldset>
        </form>
        <p class="mt-3 text-base-content/65">
          Address search covers the country set by COUNTRY_CODE in .env, not the regions above.
        </p>
      </details>

      <div :if={not @ready?} class="mt-4 text-sm">
        <p :if={@checks == []}>Checking the installation…</p>
        <p :for={check <- Preflight.failures(@checks)} class="text-error">
          {check.remedy || check.detail}
        </p>
        <button phx-click="recheck" disabled={@checking} class="btn btn-ghost btn-sm mt-1">
          {if @checking, do: "Checking…", else: "Check again"}
        </button>
      </div>
      <.error_line error={@error} />

      <footer class="mt-6 flex flex-wrap items-center justify-between gap-3">
        <.back />
        <div class="flex flex-wrap items-center gap-4">
          <span class="text-sm text-base-content/65">
            Download <strong class="text-base-content">{@size}</strong>{if @transit?,
              do: " + timetables"}
          </span>
          <button
            phx-click="install"
            phx-disable-with="Starting…"
            disabled={not @ready?}
            class="btn btn-primary"
          >
            Install
          </button>
        </div>
      </footer>
    </section>
    """
  end

  attr :region, :any, required: true
  attr :status, :any, required: true
  attr :form, :map, default: nil
  attr :catalog, :list, default: []

  defp timetable(%{status: :missing} = assigns) do
    ~H"""
    <div data-role="timetable" class="text-sm">
      <p class="font-semibold text-warning">
        No timetable for {short(@region)} yet
        <button
          :if={!(@form && @form.region == @region.name)}
          phx-click="add_timetable"
          phx-value-region={@region.name}
          class="link ml-1 font-normal text-base-content"
        >
          Add timetable link
        </button>
      </p>
      <.form
        :if={@form && @form.region == @region.name}
        for={%{}}
        as={:timetable}
        id="timetable-form"
        phx-submit="save_timetable"
        class="mt-3"
      >
        <input type="hidden" name="timetable[region]" value={@region.name} />
        <.input name="timetable[name]" id="timetable-name" value="" label="Name" required />
        <.input
          name="timetable[url]"
          id="timetable-url"
          value=""
          type="url"
          label="GTFS ZIP link"
          required
        />
        <.input
          name="timetable[realtime_url]"
          id="timetable-realtime"
          value=""
          type="url"
          label="Live times link (optional)"
        />
        <p :if={@form.error} role="alert" class="mb-3 text-error">{@form.error}</p>
        <div class="flex gap-2">
          <button class="btn btn-primary btn-sm">Save</button>
          <button type="button" phx-click="cancel_timetable" class="btn btn-ghost btn-sm">
            Cancel
          </button>
        </div>
      </.form>
    </div>
    """
  end

  defp timetable(%{status: {:off, source}} = assigns) do
    assigns = assign(assigns, source: source)

    ~H"""
    <p data-role="timetable" class="text-sm">
      {@source["name"]} is turned off. Turn it on in
      <.link navigate="/transport-data?from=setup&step=2" class="link">Transport data</.link>
    </p>
    """
  end

  defp timetable(%{status: {_, source}} = assigns) do
    assigns =
      assign(assigns,
        source: source,
        part?: not TimetablePlan.covers_all?(source, assigns.region.name, assigns.catalog)
      )

    ~H"""
    <p data-role="timetable" class="flex items-start gap-1.5 text-sm font-semibold text-success">
      {icon("check", class: "mt-0.5 size-4 shrink-0")}
      <span>
        Timetable{if @part?, do: " for part of #{short(@region)}"}: {@source["name"]}{if live?(@source), do: " · live times"}
      </span>
    </p>
    """
  end

  defp download_size(regions) do
    known = Enum.filter(regions, &is_integer(&1.pbf_bytes))

    cond do
      known == [] -> "size unknown"
      length(known) < length(regions) -> "~" <> RegionCatalog.format_bytes(bytes(known)) <> "+"
      true -> "~" <> RegionCatalog.format_bytes(bytes(known))
    end
  end

  defp bytes(regions), do: Enum.sum(Enum.map(regions, & &1.pbf_bytes))

  defp live?(source),
    do: source["realtime_url"] not in [nil, ""] and source["realtime"] != false
end
