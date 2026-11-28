defmodule AtlasWeb.TransitSourcesLiveTest do
  use AtlasWeb.ConnCase, async: false
  import Phoenix.LiveViewTest
  alias Atlas.Control.TransitSources

  test "find and connect a region provider, disable realtime, and return to wizard", %{conn: conn} do
    {:ok, view, _} = live(conn, ~p"/transport-data?from=setup")
    assert has_element?(view, "a[href='/setup']", "Back to setup")
    refute render(view) =~ "Street data is installed separately"
    view |> element("form[phx-change=search]") |> render_change(%{"query" => "Japan"})
    assert render(view) =~ "Not in our list."
    view |> element("form[phx-change=search]") |> render_change(%{"query" => "Germany"})
    view |> element("button[phx-click=connect]") |> render_click()
    assert has_element?(view, "#source-vbb", "Not downloaded yet")

    assert has_element?(
             view,
             "#source-vbb button[role=switch][phx-value-field=enabled][aria-checked=true]"
           )

    view |> element("#source-vbb button[phx-value-field=realtime]") |> render_click()
    assert hd(TransitSources.enabled())["realtime"] == false

    assert has_element?(
             view,
             "#source-vbb button[role=switch][phx-value-field=realtime][aria-checked=false]",
             "Live times"
           )

    {:ok, refreshed, _} = live(conn, ~p"/transport-data")

    assert has_element?(
             refreshed,
             "#source-vbb button[phx-value-field=realtime][aria-checked=false]"
           )

    refreshed |> element("#source-vbb button[phx-value-field=enabled]") |> render_click()

    assert has_element?(
             refreshed,
             "#source-vbb button[phx-value-field=realtime][disabled][title='Turn the source on first']"
           )

    {:ok, from_what, _} = live(conn, ~p"/transport-data?from=setup&step=2")
    assert has_element?(from_what, "a[href='/setup?step=2']", "Back to setup")
    # The wizard has no step 3 to return to by link.
    {:ok, stale, _} = live(conn, ~p"/transport-data?from=setup&step=3")
    assert has_element?(stale, "a[href='/setup']", "Back to setup")
  end

  test "add a manual schedule-only source and do not render its secret", %{conn: conn} do
    {:ok, view, _} = live(conn, ~p"/transport-data")
    view |> element("button[phx-click=add]") |> render_click()

    view
    |> form("#custom-source",
      source: %{
        name: "My City",
        coverage: "Town",
        url: "https://example.test/gtfs.zip",
        header_name: "Authorization",
        header_value: "my-secret"
      }
    )
    |> render_submit()

    assert render(view) =~ "Saved. Not applied yet."
    assert render(view) =~ "Schedule only"
    assert render(view) =~ "API key saved"
    refute render(view) =~ "my-secret"
    refute has_element?(view, "#custom-source")
    assert [%{"name" => "My City"}] = TransitSources.enabled()
  end
end
