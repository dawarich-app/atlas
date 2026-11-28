defmodule AtlasWeb.SetupLive do
  use AtlasWeb, :live_view

  alias AtlasWeb.Layouts
  alias AtlasWeb.SetupLive.{InstallStep, WhatStep, WhereStep}

  alias Atlas.Control.{
    ApplyTimeline,
    Onboarding,
    Preflight,
    RegionCatalog,
    RegionTree,
    Safe,
    TransitSources
  }

  @impl true
  def mount(params, _session, socket) do
    if connected?(socket) do
      Phoenix.PubSub.subscribe(Atlas.PubSub, Onboarding.topic())
      Phoenix.PubSub.subscribe(Atlas.PubSub, "control:status")
      Phoenix.PubSub.subscribe(Atlas.PubSub, ApplyTimeline.topic())
    end

    job = Onboarding.job()
    draft = Onboarding.draft()

    step =
      cond do
        job && job["status"] in ~w(preparing starting waiting) -> 3
        params["step"] in ~w(1 2) -> String.to_integer(params["step"])
        job && job["status"] == "failed" -> 3
        # Drafts from the old four-step wizard may hold step 4.
        true -> min(draft["step"], 3)
      end

    {:ok,
     socket
     |> assign(
       page_title: "Set up Atlas",
       draft: draft,
       step: step,
       regions: RegionCatalog.all(),
       query: "",
       job: job,
       error: nil,
       checks: Preflight.results(),
       checking: false,
       timeline: Safe.call(&ApplyTimeline.current/0, nil),
       installation_details_open: false,
       service_logs: nil,
       statuses: snapshots(),
       timetable_form: nil
     )
     |> assign_plan(), layout: false}
  end

  @impl true
  def handle_event("region_search", %{"query" => query}, socket),
    do: {:noreply, assign(socket, query: query)}

  def handle_event("region", %{"name" => name}, socket) do
    if socket.assigns.step == 1 and Enum.any?(socket.assigns.regions, &(&1.name == name)) do
      {:noreply, save(socket, "regions", pick_region(socket, name))}
    else
      {:noreply, socket}
    end
  end

  def handle_event("capability", %{"name" => name}, socket) do
    if name in Onboarding.capabilities() and socket.assigns.step == 2 do
      {:noreply, save(socket, "capabilities", toggle(socket.assigns.draft["capabilities"], name))}
    else
      {:noreply, socket}
    end
  end

  def handle_event("backend", %{"backend" => backend}, socket) when backend in ~w(motis otp),
    do: {:noreply, save(socket, "backend", backend)}

  def handle_event("add_timetable", %{"region" => region}, socket),
    do: {:noreply, assign(socket, timetable_form: %{region: region, error: nil})}

  def handle_event("cancel_timetable", _, socket),
    do: {:noreply, assign(socket, timetable_form: nil)}

  def handle_event("save_timetable", %{"timetable" => params}, socket) do
    region = Enum.find(socket.assigns.regions, &(&1.name == params["region"]))

    result =
      if region,
        do:
          TransitSources.add(
            Map.merge(params, %{"regions" => [region.name], "coverage" => region.label})
          ),
        else: {:error, "This region is no longer available."}

    case result do
      :ok ->
        {:noreply, socket |> assign(timetable_form: nil) |> assign_plan()}

      {:error, message} ->
        {:noreply, assign(socket, timetable_form: %{region: params["region"], error: message})}
    end
  end

  def handle_event("next", _, socket) do
    if socket.assigns.step == 1 and socket.assigns.draft["regions"] == [],
      do: {:noreply, assign(socket, error: "Choose at least one region.")},
      else: {:noreply, step(socket, min(socket.assigns.step + 1, 2))}
  end

  def handle_event("back", _, socket) do
    if socket.assigns.step == 2 or
         (socket.assigns.job && socket.assigns.job["status"] in ~w(failed complete)),
       do: {:noreply, step(socket, max(socket.assigns.step - 1, 1))},
       else: {:noreply, socket}
  end

  def handle_event("skip", _, socket) do
    Onboarding.dismiss()
    {:noreply, push_navigate(socket, to: ~p"/")}
  end

  def handle_event("install", _, socket) do
    case Safe.call(
           fn -> Onboarding.install(socket.assigns.draft) end,
           {:error, "Setup service is unavailable. Restart Atlas and try again."}
         ) do
      :ok ->
        {:noreply,
         socket
         |> assign(step: 3, job: Onboarding.job(), error: nil, draft: Onboarding.draft())
         |> assign_plan()}

      {:error, message} ->
        {:noreply, assign(socket, error: message)}
    end
  end

  def handle_event("retry_service", %{"name" => name}, socket) do
    case Safe.call(
           fn -> Onboarding.retry_service(name) end,
           {:error, "Setup service is unavailable."}
         ) do
      :ok -> {:noreply, assign(socket, error: nil)}
      {:error, message} -> {:noreply, assign(socket, error: message)}
    end
  end

  def handle_event("recheck", _, socket),
    do: {:noreply, socket |> assign(checking: true) |> start_async(:checks, &Preflight.refresh/0)}

  def handle_event("toggle_installation_details", _, socket),
    do:
      {:noreply,
       assign(socket, installation_details_open: not socket.assigns.installation_details_open)}

  def handle_event("dismiss_timeline", _, socket), do: {:noreply, assign(socket, timeline: nil)}

  def handle_event("open_logs", %{"name" => name}, socket),
    do: {:noreply, AtlasWeb.LogViewer.open(socket, name)}

  def handle_event("close_logs", _, socket), do: {:noreply, AtlasWeb.LogViewer.close(socket)}

  @impl true
  def handle_async(:checks, {:ok, checks}, socket),
    do: {:noreply, assign(socket, checks: checks, checking: false)}

  def handle_async(:checks, {:exit, _}, socket),
    do: {:noreply, assign(socket, checking: false, error: "Could not run installation checks.")}

  @impl true
  def handle_info({:setup_job, job}, socket),
    do: {:noreply, assign(socket, job: job, statuses: snapshots())}

  def handle_info(:status_changed, socket),
    do: {:noreply, assign(socket, statuses: snapshots(), checks: Preflight.results())}

  def handle_info({:timeline, timeline}, socket),
    do: {:noreply, assign(socket, timeline: timeline)}

  def handle_info({:log_line, line}, socket),
    do: {:noreply, AtlasWeb.LogViewer.line(socket, line)}

  def handle_info({:log_eof, code}, socket),
    do: {:noreply, AtlasWeb.LogViewer.eof(socket, code)}

  def handle_info(_, socket), do: {:noreply, socket}

  defp step(socket, number),
    do: socket |> save("step", number) |> assign(step: number, error: nil, timetable_form: nil)

  defp save(socket, key, value) do
    draft = Map.put(socket.assigns.draft, key, value)
    Onboarding.save_draft(draft)
    socket |> assign(draft: draft, error: nil) |> assign_plan()
  end

  defp assign_plan(socket),
    do:
      assign(socket,
        timetables: Onboarding.timetable_plan(socket.assigns.draft, socket.assigns.regions)
      )

  # Picking a region absorbs the picked regions inside it; a region inside a
  # picked one is already covered, so picking it changes nothing.
  defp pick_region(socket, name) do
    %{draft: %{"regions" => picked}, regions: catalog} = socket.assigns

    cond do
      name in picked -> List.delete(picked, name)
      Enum.any?(picked, &RegionTree.within?(name, &1, catalog)) -> picked
      true -> Enum.reject(picked, &RegionTree.within?(&1, name, catalog)) ++ [name]
    end
  end

  defp toggle(values, value),
    do: if(value in values, do: List.delete(values, value), else: values ++ [value])

  defp snapshots, do: Map.new(~w(photon valhalla overpass motis otp), &{&1, Safe.snapshot(&1)})

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <main
        id="setup-wizard"
        class="fixed inset-0 overflow-y-auto overscroll-contain bg-base-200 px-4 py-8 sm:py-12"
      >
        <div class="mx-auto max-w-3xl">
          <header class="mb-6 flex flex-wrap items-center justify-between gap-3">
            <ol class="flex flex-wrap items-center gap-2 text-sm" aria-label="Setup progress">
              <li
                :for={{title, n} <- [{"Where", 1}, {"What", 2}, {"Install", 3}]}
                aria-current={if @step == n, do: "step"}
                class={[
                  "flex items-center gap-2 font-semibold",
                  cond do
                    @step == n -> "text-primary"
                    @step > n -> "text-base-content"
                    true -> "text-base-content/45"
                  end
                ]}
              >
                <span :if={n > 1} aria-hidden="true" class="h-0.5 w-4 bg-base-300"></span>
                {n} {title}
              </li>
            </ol>
            <button :if={@step < 3} phx-click="skip" class="btn btn-ghost btn-sm">
              Set up later
            </button>
          </header>

          <WhereStep.render
            :if={@step == 1}
            draft={@draft}
            regions={@regions}
            query={@query}
            error={@error}
          />
          <WhatStep.render
            :if={@step == 2}
            draft={@draft}
            regions={@regions}
            timetables={@timetables}
            timetable_form={@timetable_form}
            checks={@checks}
            checking={@checking}
            error={@error}
          />
          <InstallStep.render
            :if={@step == 3}
            draft={@draft}
            regions={@regions}
            job={@job}
            statuses={@statuses}
            timeline={@timeline}
            installation_details_open={@installation_details_open}
            error={@error}
          />
        </div>
      </main>
      <AtlasWeb.Settings.LogsModal.logs_modal
        :if={@service_logs}
        name={@service_logs.name}
        logs={@service_logs}
        show_status={false}
      />
    </Layouts.app>
    """
  end
end
