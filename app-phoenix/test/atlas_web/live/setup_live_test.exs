defmodule AtlasWeb.SetupLiveTest do
  use AtlasWeb.ConnCase, async: false
  import Phoenix.LiveViewTest
  alias Atlas.Control.{Onboarding, RegionSelection}

  test "step 1 asks where first, requires a region and leaves Settings alone", %{conn: conn} do
    RegionSelection.toggle("germany")
    {:ok, view, _} = live(conn, ~p"/setup")
    assert has_element?(view, "h2#setup-step-title", "Where will you use Atlas?")
    assert has_element?(view, "button[phx-value-name='gf:france']")
    refute render(view) =~ "Photon"

    assert view |> element("button[phx-click=next]") |> render_click() =~
             "Choose at least one region."

    view |> element("button[phx-value-name=berlin]") |> render_click()
    assert has_element?(view, "[aria-label='Selected regions'] button", "Berlin")
    view |> element("button[phx-click=next]") |> render_click()
    assert has_element?(view, "h2#setup-step-title", "What do you need in Berlin?")
    assert Onboarding.draft()["regions"] == ["berlin"]
    assert RegionSelection.active_names() == ["germany"]

    view |> element("#setup-back") |> render_click()
    assert has_element?(view, "button[phx-value-name=berlin][aria-pressed=true]")
    refute has_element?(view, "#setup-back")
  end

  test "choosing a country absorbs the regions already picked inside it", %{conn: conn} do
    {:ok, view, _} = live(conn, ~p"/setup")
    view |> element("button[phx-value-name=berlin]") |> render_click()
    view |> element("button[phx-value-name=germany]") |> render_click()
    assert Onboarding.draft()["regions"] == ["germany"]
    assert has_element?(view, "[role=status]", "Germany includes Berlin.")
    view |> element("form[phx-change=region_search]") |> render_change(%{"query" => "ber"})
    refute has_element?(view, "[role=status]", "includes")
    view |> element("form[phx-change=region_search]") |> render_change(%{"query" => ""})
    refute has_element?(view, "[aria-label='Selected regions'] button", "Berlin")
    assert has_element?(view, "button[phx-value-name=berlin][disabled]", "Included in Germany")

    # Clicking a covered region does not re-add it.
    render_click(view, "region", %{"name" => "berlin"})
    assert Onboarding.draft()["regions"] == ["germany"]

    view |> element("[aria-label='Selected regions'] button", "Germany") |> render_click()
    view |> element("button[phx-value-name=berlin]") |> render_click()
    assert Onboarding.draft()["regions"] == ["berlin"]

    # Containment follows the extract shapes, not only the catalog tree.
    render_click(view, "region", %{"name" => "gf:brandenburg"})
    assert Onboarding.draft()["regions"] == ["gf:brandenburg"]

    # Aachen's extract reaches into the Netherlands and Belgium: Germany keeps it.
    render_click(view, "region", %{"name" => "bbbike:aachen"})
    render_click(view, "region", %{"name" => "germany"})
    assert Onboarding.draft()["regions"] == ["bbbike:aachen", "germany"]
  end

  test "picking a search result clears the search", %{conn: conn} do
    {:ok, view, _} = live(conn, ~p"/setup")
    view |> element("form[phx-change=region_search]") |> render_change(%{"query" => "potsdam"})
    refute has_element?(view, "button[phx-value-name='gf:france']")

    view |> element("button[phx-value-name='bbbike:potsdam']") |> render_click()
    assert has_element?(view, "[aria-label='Selected regions'] button", "Potsdam")
    assert has_element?(view, "#setup-region-search[value='']")
    assert has_element?(view, "button[phx-value-name='gf:france']")
  end

  test "the globe is told which outlines to draw as regions change", %{conn: conn} do
    Onboarding.save_draft(%{
      "capabilities" => ["routing"],
      "regions" => ["berlin"],
      "backend" => "motis",
      "step" => 1
    })

    {:ok, view, _} = live(conn, ~p"/setup")
    assert_push_event(view, "globe:regions", %{keys: ["bbbike:berlin"], planet: false})

    view |> element("button[phx-value-name=germany]") |> render_click()
    assert_push_event(view, "globe:regions", %{keys: ["gf:germany"], planet: false})

    # Back from Install mounts a fresh globe; it needs the regions again.
    draft = %{
      "capabilities" => ["routing"],
      "regions" => ["berlin"],
      "backend" => "motis",
      "step" => 3
    }

    Onboarding.save_draft(draft)

    Atlas.Settings.set(
      "setup_job",
      Jason.encode!(%{"id" => "x", "draft" => draft, "status" => "failed"})
    )

    {:ok, view, _} = live(conn, ~p"/setup")
    assert_push_event(view, "globe:regions", _)
    view |> element("#setup-back") |> render_click()
    assert_push_event(view, "globe:regions", %{keys: ["bbbike:berlin"]})

    Onboarding.save_draft(%{Onboarding.draft() | "regions" => ["planet"]})
    {:ok, view, _} = live(conn, ~p"/setup")
    assert_push_event(view, "globe:regions", %{planet: true})
  end

  test "Where and What show the globe, Install does not", %{conn: conn} do
    # pan-y: a finger starting on the globe still scrolls the page vertically.
    globe =
      "#setup-globe[phx-hook=SetupGlobe][phx-update=ignore][aria-hidden=true] canvas.touch-pan-y"

    {:ok, view, _} = live(conn, ~p"/setup?step=1")
    assert has_element?(view, globe)
    # Top-aligned: the card growing (timetables on step 2) never moves the globe.
    assert has_element?(view, "#setup-layout[class*='lg:items-start'] #setup-globe")

    Onboarding.save_draft(%{Onboarding.draft() | "regions" => ["berlin"]})
    {:ok, view, _} = live(conn, ~p"/setup?step=2")
    assert has_element?(view, globe)

    draft = %{
      "capabilities" => ["routing"],
      "regions" => ["berlin"],
      "backend" => "motis",
      "step" => 3
    }

    Atlas.Settings.set(
      "setup_job",
      Jason.encode!(%{"id" => "x", "draft" => draft, "status" => "waiting"})
    )

    {:ok, view, _} = live(conn, ~p"/setup")
    refute has_element?(view, "#setup-globe")
  end

  test "picks live in the footer so the search and list stay put", %{conn: conn} do
    {:ok, view, _} = live(conn, ~p"/setup?step=1")
    assert has_element?(view, "footer", "Smaller regions install faster.")

    view |> element("button[phx-value-name=germany]") |> render_click()
    assert has_element?(view, "footer [aria-label='Selected regions'] button", "Germany")
    refute has_element?(view, "footer", "Smaller regions install faster.")
    # Selection reads from the row's colour, not a leading check mark.
    refute has_element?(view, "button[phx-value-name=germany][aria-pressed=true] svg")
  end

  test "the region list keeps its height while searching, even with no matches", %{conn: conn} do
    {:ok, view, _} = live(conn, ~p"/setup?step=1")
    assert has_element?(view, "#setup-region-list.h-72 button[phx-value-name=germany]")

    view |> element("form[phx-change=region_search]") |> render_change(%{"query" => "zzzz"})
    assert has_element?(view, "#setup-region-list.h-72", "No matches")
  end

  test "with no search, chosen regions head the list", %{conn: conn} do
    Onboarding.save_draft(%{Onboarding.draft() | "regions" => ["gf:us", "berlin"]})
    {:ok, view, _} = live(conn, ~p"/setup?step=1")

    list = view |> element("#setup-region-list") |> render()

    names =
      Regex.scan(~r/phx-value-name="([^"]+)"/, list, capture: :all_but_first) |> List.flatten()

    assert Enum.take(names, 2) == ["gf:us", "berlin"]
    assert Enum.count(names, &(&1 == "berlin")) == 1
    assert "gf:france" in names
  end

  test "a draft saved by the old four-step wizard opens on a valid step", %{conn: conn} do
    Onboarding.save_draft(%{
      "capabilities" => ["routing"],
      "regions" => ["berlin"],
      "backend" => "motis",
      "step" => 4
    })

    # No installation was started, so the old review/install step reopens on What.
    {:ok, view, _} = live(conn, ~p"/setup")
    assert has_element?(view, "#setup-step-title", "What do you need in Berlin?")
    assert has_element?(view, "[aria-current=step]", "What")
  end

  test "a saved draft drops regions that left the catalog or sit inside another", %{conn: conn} do
    Onboarding.save_draft(%{
      "capabilities" => ["routing"],
      "regions" => ["berlin", "gf:no-longer-listed", "germany"],
      "backend" => "motis",
      "step" => 1
    })

    {:ok, view, _} = live(conn, ~p"/setup")
    assert view |> element("[aria-label='Selected regions']") |> render() =~ "Germany"
    refute has_element?(view, "[aria-label='Selected regions'] button", "Berlin")
    # Shown cleaned up, but the saved draft only changes on the next real edit.
    assert Onboarding.draft()["regions"] == ["berlin", "gf:no-longer-listed", "germany"]
    view |> element("button[phx-click=next]") |> render_click()
    assert Onboarding.draft()["regions"] == ["germany"]
  end

  test "headings name the chosen regions in words", %{conn: conn} do
    draft = %{
      "capabilities" => ["routing"],
      "regions" => ["berlin", "bbbike:london"],
      "backend" => "motis",
      "step" => 2
    }

    Onboarding.save_draft(draft)
    {:ok, view, _} = live(conn, ~p"/setup")
    assert has_element?(view, "#setup-step-title", "What do you need in Berlin and London?")

    Onboarding.save_draft(%{draft | "regions" => ~w(berlin bbbike:london gf:france gf:italy)})
    {:ok, view, _} = live(conn, ~p"/setup")

    assert has_element?(
             view,
             "#setup-step-title",
             "What do you need in Berlin, London and 2 more?"
           )

    Atlas.Settings.set(
      "setup_job",
      Jason.encode!(%{"id" => "x", "draft" => draft, "status" => "waiting"})
    )

    {:ok, view, _} = live(conn, ~p"/setup")
    assert has_element?(view, "#setup-step-title", "Setting up Berlin and London")
  end

  test "step 2 shows the catalog timetable and hides engine choice under Advanced", %{conn: conn} do
    Onboarding.save_draft(%{
      "capabilities" => ["transit"],
      "regions" => ["berlin"],
      "backend" => "motis",
      "step" => 2
    })

    {:ok, view, _} = live(conn, ~p"/setup")
    assert has_element?(view, "[data-role=timetable]", "Timetable: VBB · Berlin and Brandenburg")
    assert has_element?(view, "details input[type=radio][value=motis][checked]")
    assert has_element?(view, "button[phx-click=install]", "Install")
    refute render(view) =~ "Ready to install"
  end

  test "step 2 says when a timetable covers only part of a region or is turned off", %{conn: conn} do
    Onboarding.save_draft(%{
      "capabilities" => ["transit"],
      "regions" => ["germany"],
      "backend" => "motis",
      "step" => 2
    })

    {:ok, view, _} = live(conn, ~p"/setup")
    assert has_element?(view, "[data-role=timetable]", "Timetable for part of Germany: VBB")

    Onboarding.save_draft(%{Onboarding.draft() | "regions" => ["gf:berlin"]})
    {:ok, view, _} = live(conn, ~p"/setup")
    assert has_element?(view, "[data-role=timetable]", "Timetable: VBB")
    refute has_element?(view, "[data-role=timetable]", "part of")

    :ok = Atlas.Control.TransitSources.connect("vbb")
    :ok = Atlas.Control.TransitSources.toggle("vbb", "enabled")
    {:ok, view, _} = live(conn, ~p"/setup")

    assert has_element?(
             view,
             "[data-role=timetable] a[href*='/transport-data']",
             "Transport data"
           )

    assert has_element?(
             view,
             "[data-role=timetable]",
             "VBB · Berlin and Brandenburg is turned off. Turn it on in Transport data"
           )

    refute has_element?(view, "button[phx-click=add_timetable]")
  end

  test "missing timetable offers an inline link form that validates", %{conn: conn} do
    Onboarding.save_draft(%{
      "capabilities" => ["transit"],
      "regions" => ["gf:france"],
      "backend" => "motis",
      "step" => 2
    })

    {:ok, view, _} = live(conn, ~p"/setup")
    assert has_element?(view, "[data-role=timetable]", "No timetable for France yet")
    view |> element("button[phx-click=add_timetable]", "Add timetable link") |> render_click()

    html =
      view
      |> form("#timetable-form", timetable: %{name: "FR", url: "nope"})
      |> render_submit()

    assert html =~ "Enter an HTTP or HTTPS URL for the GTFS ZIP."
    assert has_element?(view, "#timetable-form")

    view
    |> form("#timetable-form", timetable: %{name: "FR", url: "https://example.test/fr.zip"})
    |> render_submit()

    refute has_element?(view, "#timetable-form")
    assert has_element?(view, "[data-role=timetable]", "Timetable: FR")
  end

  test "install waits for installation checks", %{conn: conn} do
    Onboarding.save_draft(%{
      "capabilities" => ["routing"],
      "regions" => ["berlin"],
      "backend" => "motis",
      "step" => 2
    })

    {:ok, view, _} = live(conn, ~p"/setup")
    assert has_element?(view, "button[phx-click=install][disabled]")
    assert has_element?(view, "button[phx-click=recheck]", "Check again")
  end

  test "install step uses human labels and hides service ids", %{conn: conn} do
    draft = %{
      "capabilities" => ["routing"],
      "regions" => ["berlin"],
      "backend" => "motis",
      "step" => 3
    }

    Onboarding.save_draft(draft)

    Atlas.Settings.set(
      "setup_job",
      Jason.encode!(%{"id" => "x", "draft" => draft, "status" => "waiting"})
    )

    {:ok, view, _} = live(conn, ~p"/setup")
    assert has_element?(view, "h2#setup-step-title", "Setting up Berlin")
    assert render(view) =~ "You can close this page — setup keeps going."
    assert has_element?(view, "[data-role=service]", "Street routes")
    refute has_element?(view, "[data-role=service]", "valhalla")
  end

  test "a finished install opens the map on the region and offers what to try", %{conn: conn} do
    draft = %{
      "capabilities" => ["search", "routing", "places", "transit"],
      "regions" => ["berlin"],
      "backend" => "motis",
      "step" => 3
    }

    Onboarding.save_draft(draft)

    Atlas.Settings.set(
      "setup_job",
      Jason.encode!(%{"id" => "x", "draft" => draft, "status" => "complete"})
    )

    {:ok, view, _} = live(conn, ~p"/setup")
    assert has_element?(view, "h2#setup-step-title", "Atlas is ready")
    open = view |> element("a", "Open map") |> render()
    assert open =~ "view=12.76%2C52.23%2C13.98%2C52.82"

    try = view |> element("[aria-label='Try it']") |> render()
    assert try =~ "Find an address"
    assert try =~ "q=Berlin&amp;scope=area"
    assert try =~ "Plan a route"
    assert try =~ "mode=transit&amp;panel=route"
    assert try =~ "categories=cafe&amp;scope=area"

    Onboarding.save_draft(%{draft | "capabilities" => ["routing"]})

    Atlas.Settings.set(
      "setup_job",
      Jason.encode!(%{
        "id" => "x",
        "draft" => %{draft | "capabilities" => ["routing"]},
        "status" => "complete"
      })
    )

    {:ok, view, _} = live(conn, ~p"/setup")
    try = view |> element("[aria-label='Try it']") |> render()
    assert try =~ "Plan a route"
    refute try =~ "Find an address"
    refute try =~ "mode=transit"
  end

  test "only features whose service already answers are offered to try" do
    berlin = %Atlas.Control.RegionCatalog{
      name: "berlin",
      label: "Berlin (city)",
      bbox: [13, 52, 14, 53]
    }

    ready = %{ready?: true, enabled?: true}
    starting = %{ready?: false, enabled?: true}
    statuses = %{"photon" => ready, "valhalla" => ready, "motis" => starting}

    labels =
      ~w(search routing transit)
      |> AtlasWeb.SetupLive.InstallStep.tries([berlin], statuses)
      |> Enum.map(&elem(&1, 0))

    assert labels == ["Find an address", "Plan a route"]
    refute AtlasWeb.SetupLive.InstallStep.all_ready?(~w(photon valhalla motis), statuses)
    assert AtlasWeb.SetupLive.InstallStep.all_ready?(~w(photon valhalla), statuses)
  end

  test "service phases read as words, and a parsed ready phase still says starting" do
    assert AtlasWeb.SetupLive.InstallStep.phase_label("building-tiles") == "Building tiles"
    assert AtlasWeb.SetupLive.InstallStep.phase_label("ready") == "Starting"
  end

  test "installation details stay open during progress and remain closed when collapsed", %{
    conn: conn
  } do
    draft = %{
      "capabilities" => ["routing"],
      "regions" => ["berlin"],
      "backend" => "motis",
      "step" => 3
    }

    Onboarding.save_draft(draft)

    Atlas.Settings.set(
      "setup_job",
      Jason.encode!(%{"id" => "details-test", "draft" => draft, "status" => "preparing"})
    )

    {:ok, view, _} = live(conn, ~p"/setup")
    now = DateTime.utc_now()

    timeline = %{
      Atlas.Control.ApplyTimeline.start(["berlin"], ["valhalla"], now)
      | job_id: "details-test"
    }

    send(view.pid, {:timeline, timeline})
    assert has_element?(view, "#installation-details-content[hidden]")
    view |> element("#installation-details-toggle") |> render_click()
    assert has_element?(view, "#installation-details-toggle[aria-expanded=true]")

    updated =
      Atlas.Control.ApplyTimeline.apply_event(
        timeline,
        {:apply_progress,
         %{
           phase: :downloading,
           item: %{
             label: "berlin.pbf",
             source: "https://example.test/berlin.pbf",
             current: 50,
             total: 100
           }
         }},
        now
      )

    send(view.pid, {:timeline, updated})
    send(view.pid, :status_changed)
    assert has_element?(view, "#installation-details-toggle[aria-expanded=true]")
    refute has_element?(view, "#installation-details-content[hidden]")
    assert has_element?(view, "#installation-details-content", "50%")
    view |> element("#installation-details-toggle") |> render_click()
    send(view.pid, {:timeline, timeline})
    assert has_element?(view, "#installation-details-content[hidden]")
  end

  test "installation details open the processing log", %{conn: conn} do
    start_supervised!(Atlas.Control.ApplyLog)
    Atlas.Control.ApplyLog.append("region apply phase: converting")

    draft = %{
      "capabilities" => ["routing"],
      "regions" => ["berlin"],
      "backend" => "motis",
      "step" => 3
    }

    Onboarding.save_draft(draft)

    Atlas.Settings.set(
      "setup_job",
      Jason.encode!(%{"id" => "logs-test", "draft" => draft, "status" => "preparing"})
    )

    {:ok, view, _} = live(conn, ~p"/setup")

    timeline = %{
      Atlas.Control.ApplyTimeline.start(["berlin"], ["valhalla"], DateTime.utc_now())
      | job_id: "logs-test"
    }

    send(view.pid, {:timeline, timeline})
    view |> element("#installation-details-toggle") |> render_click()

    view
    |> element(
      ~s(#installation-details-content button[phx-click=open_logs][phx-value-name=apply])
    )
    |> render_click()

    assert view |> element(~s([data-role="logs-modal"])) |> render() =~
             "region apply phase: converting"

    send(view.pid, {:log_line, "[=====>     ]  45%"})
    assert render(view) =~ "45%"

    view |> element("button[phx-click=close_logs]") |> render_click()
    refute has_element?(view, ~s([data-role="logs-modal"]))
  end

  test "skipping returns to map and suppresses first run", %{conn: conn} do
    {:ok, view, _} = live(conn, ~p"/setup")
    view |> element("header button[phx-click=skip]") |> render_click()
    assert_redirect(view, ~p"/")
    assert Atlas.Settings.get("setup_dismissed") == "true"
  end

  test "Settings provides a way back to the wizard", %{conn: conn} do
    {:ok, view, _} = live(conn, ~p"/")
    render_hook(view, "select_tab", %{"tab" => "settings"})
    assert has_element?(view, "a[href='/setup']", "Setup wizard")
  end
end
