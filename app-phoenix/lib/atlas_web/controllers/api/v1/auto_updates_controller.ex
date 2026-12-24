defmodule AtlasWeb.Api.V1.AutoUpdatesController do
  use AtlasWeb.Api.V1.BaseController
  alias Atlas.Control.AutoUpdates
  alias AtlasWeb.Schemas
  import OpenApiSpex.Operation, only: [response: 3]

  operation(:show,
    summary: "List auto-update settings and last update dates by tool",
    description: """
    Image timestamps record successful Docker pulls. Dataset timestamps identify the
    active source version, which may predate publication. Missing dates are null.
    Schedules are the desired settings. Worker confirmation and data checks are independent.
    """,
    responses: %{
      200 => response("Update settings", "application/json", Schemas.AutoUpdatesResponse)
    }
  )

  def show(conn, _params) do
    json(conn, %{data: AutoUpdates.summary(), meta: meta(conn)})
  end
end
