defmodule AtlasWeb.GeodataController do
  use AtlasWeb, :controller
  alias Atlas.Control.GeodataSchedules, as: Schedules

  plug :authenticate

  defp authenticate(conn, _) do
    conn = put_resp_header(conn, "cache-control", "no-store")

    with [auth] <- get_req_header(conn, "authorization"),
         {:ok, host} <- Schedules.authenticate(auth),
         {:ok, jobs} <- Schedules.catalog(),
         true <- Enum.any?(jobs, fn {_, job} -> job.host == host end) do
      conn |> assign(:jobs, jobs) |> assign(:plan, Schedules.plan(jobs, host))
    else
      _ -> conn |> send_resp(403, "") |> halt()
    end
  end

  def show(conn, _), do: json(conn, conn.assigns.plan)

  def ack(conn, params) do
    plan = conn.assigns.plan

    if params["revision"] == plan.revision do
      case Schedules.acknowledge(conn.assigns.jobs, plan, Map.get(params, "datasets", %{})) do
        :ok -> send_resp(conn, 204, "")
        :conflict -> send_resp(conn, 409, "")
        :invalid -> send_resp(conn, 422, "")
      end
    else
      send_resp(conn, 409, "")
    end
  end
end
