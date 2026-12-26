defmodule AtlasWeb.Admin.GeodataLive do
  use AtlasWeb, :live_view
  alias Atlas.Control.GeodataSchedules, as: Schedules

  @frequencies %{
    "hourly" => "Hourly",
    "daily" => "Daily",
    "weekly" => "Weekly",
    "first_weekday" => "First occurrence each month",
    "monthly" => "Day of month"
  }

  @impl true
  def mount(_, _, socket) do
    case Schedules.catalog() do
      {:ok, jobs} ->
        if connected?(socket), do: Process.send_after(self(), :sync, 30_000)
        {:ok, socket |> assign(page_title: "Geodata updates", drafts: %{}) |> load(jobs)}

      :error ->
        {:ok,
         socket
         |> put_flash(:error, "Geodata policy unavailable.")
         |> redirect(to: ~p"/admin/services")}
    end
  end

  defp load(socket, jobs) do
    groups = jobs |> Map.values() |> Enum.group_by(& &1.host) |> Enum.sort()
    assign(socket, jobs: jobs, groups: groups, statuses: statuses(jobs))
  end

  defp statuses(jobs) do
    jobs
    |> Map.values()
    |> Enum.map(& &1.host)
    |> Enum.uniq()
    |> Map.new(&{&1, Schedules.confirmation(jobs, &1)})
  end

  @impl true
  def handle_info(:sync, socket) do
    Process.send_after(self(), :sync, 30_000)

    case Schedules.catalog() do
      {:ok, jobs} when jobs == socket.assigns.jobs ->
        {:noreply, assign(socket, statuses: statuses(jobs))}

      _ ->
        {:noreply,
         put_flash(socket, :error, "Policy changed or unavailable. Reload before editing.")}
    end
  end

  @impl true
  def handle_event("edit", %{"job_id" => id, "revision" => revision, "timing" => draft}, socket) do
    with %{kinds: kinds} <- socket.assigns.jobs[id],
         true <- draft["kind"] in kinds do
      draft =
        case draft do
          %{"kind" => "hourly", "at" => <<_::binary-size(2), ":", minute::binary-size(2)>>} ->
            %{draft | "at" => "00:" <> minute}

          _ ->
            draft
        end

      days = Schedules.days(draft["kind"])
      draft = if draft["day"] in days, do: draft, else: Map.put(draft, "day", hd(days))

      {:noreply,
       update(socket, :drafts, fn drafts ->
         Map.update(drafts, id, %{revision: revision, timing: draft}, &%{&1 | timing: draft})
       end)}
    else
      _ -> {:noreply, socket}
    end
  end

  def handle_event("save", %{"job_id" => id, "revision" => revision, "timing" => timing}, socket) do
    with :ok <- Schedules.save(id, revision, timing),
         {:ok, jobs} <- Schedules.catalog() do
      {:noreply,
       socket
       |> load(jobs)
       |> update(:drafts, &Map.delete(&1, id))
       |> put_flash(:info, "Schedule saved. Check the server sync status below.")}
    else
      _ ->
        {:noreply,
         put_flash(socket, :error, "Invalid or outdated schedule. Reload and check the values.")}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="mx-auto max-w-5xl space-y-8">
      <header>
        <h1 class="text-2xl font-bold">Geodata updates</h1>
        <p class="mt-2 text-sm text-base-content/75">
          Each server keeps its last applied schedule if Atlas goes offline.
          Saving a schedule does not approve a release or update a Docker image.
        </p>
      </header>
      <section :for={{host, entries} <- @groups} class="space-y-3">
        <div class="flex flex-wrap items-center gap-3">
          <h2 class="font-mono font-semibold">{host}</h2>
          <span :if={Enum.any?(entries, & &1.timing)} class={["badge badge-soft", if(@statuses[host].status == "Applied", do: "badge-success", else: "badge-warning")]}>
            {@statuses[host].status}
          </span>
        </div>
        <div class="divide-y divide-base-300 rounded-xl border border-base-300">
          <.row :for={job <- Enum.sort_by(entries, & &1.id)} job={job} report={@statuses[host].datasets[job.dataset] || %{}} draft={@drafts[job.id]} />
        </div>
      </section>
    </div>
    """
  end

  defp minute_options do
    for n <- 0..59 do
      minute = String.pad_leading(to_string(n), 2, "0")
      {minute, "00:" <> minute}
    end
  end

  defp utc(nil), do: "—"
  defp utc(seconds), do: seconds |> DateTime.from_unix!() |> Calendar.strftime("%Y-%m-%d %H:%M")

  defp row(assigns) do
    draft =
      assigns.draft ||
        %{timing: assigns.job.timing, revision: Schedules.revision(assigns.job.timing)}

    assigns =
      assign(assigns,
        health: Schedules.health(assigns.job, assigns.report),
        frequencies: @frequencies,
        timing: draft.timing,
        revision: draft.revision
      )

    ~H"""
    <article id={"job-#{@job.id}"} class="p-5">
      <div class="flex flex-wrap items-center justify-between gap-2">
        <h3 class="font-semibold">{@job.label}</h3>
        <%= if @job.shared_with do %>
          <a class="link text-sm" href={"#job-#{@job.shared_with}"}>Shared schedule · {@job.shared_with}</a>
        <% else %>
          <span class="text-sm text-base-content/70">{if @timing, do: @job.zone, else: "Continuous replication"}</span>
        <% end %>
      </div>
      <p class="mt-1 text-sm text-base-content/70">{@job.note}</p>
      <div id={"health-#{@job.id}"} class="mt-2 flex flex-wrap items-center gap-x-4 gap-y-1 text-xs tabular-nums">
        <span class={["badge badge-sm badge-soft", if(@health == "Healthy", do: "badge-success", else: "badge-warning")]}>{@health}</span>
        <span :if={@report["running_since"]}>Started · {utc(@report["running_since"])} UTC</span>
        <span :if={@report["updated_at"]}>Last verified version · {utc(@report["updated_at"])} UTC</span>
        <span :if={@report["verified_at"]}>Source verified · {utc(@report["verified_at"])} UTC</span>
        <span :if={@report["checked_at"]}>Collector · {utc(@report["checked_at"])} UTC</span>
      </div>
      <form :if={@timing} id={"schedule-#{@job.id}"} phx-submit="save" phx-change="edit"
        class="mt-3 flex flex-wrap items-end gap-3">
        <input type="hidden" name="job_id" value={@job.id} />
        <input type="hidden" name="revision" value={@revision} />
        <.input type="select" name="timing[kind]" id={"kind-#{@job.id}"} label="Repeat"
          options={Enum.map(@job.kinds, &{@frequencies[&1], &1})} value={@timing["kind"]}/>
        <input :if={@timing["kind"] in ["hourly", "daily"]} type="hidden" name="timing[day]" value="" />
        <.input :if={@timing["kind"] not in ["hourly", "daily"]} type="select" name="timing[day]" id={"day-#{@job.id}"}
          label="Day" options={Schedules.days(@timing["kind"])} value={@timing["day"]}/>
        <.input :if={@timing["kind"] == "hourly"} type="select" name="timing[at]" id={"time-#{@job.id}"}
          label="Minute past the hour" options={minute_options()} value={@timing["at"]} />
        <.input :if={@timing["kind"] != "hourly"} type="time" name="timing[at]" id={"time-#{@job.id}"} label="Start time" required value={@timing["at"]}/>
        <button class="btn btn-primary mb-1" phx-disable-with="Saving…">Save schedule</button>
        <span :if={@timing != @job.timing} class="mb-3 text-xs text-base-content/70">Unsaved changes</span>
      </form>
    </article>
    """
  end
end
