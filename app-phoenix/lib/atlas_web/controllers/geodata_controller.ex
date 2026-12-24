defmodule AtlasWeb.GeodataController do
  use AtlasWeb, :controller
  alias Atlas.Control.GeodataSchedules, as: Schedules

  plug :authenticate

  defp authenticate(conn, _) do
    conn = put_resp_header(conn, "cache-control", "no-store")

    with [auth] <- get_req_header(conn, "authorization"),
         {:ok, host} <- Schedules.authenticate(auth),
         {:ok, jobs} <- Schedules.catalog(),
         %{jobs: timers} = plan when map_size(timers) > 0 <- Schedules.plan(jobs, host) do
      assign(conn, :plan, plan)
    else
      _ -> conn |> send_resp(403, "") |> halt()
    end
  end

  def show(conn, _), do: json(conn, conn.assigns.plan)

  def ack(conn, params) do
    plan = conn.assigns.plan

    if params["revision"] == plan.revision do
      {:ok, _} = Schedules.acknowledge(plan.host, plan.revision)
      send_resp(conn, 204, "")
    else
      send_resp(conn, 409, "")
    end
  end
end
