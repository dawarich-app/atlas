defmodule AtlasWeb.Api.V1.ValhallaController do
  use AtlasWeb.Api.V1.BaseController

  alias Atlas.Maps.Upstream.Passthrough
  alias AtlasWeb.Schemas

  import OpenApiSpex.Operation, only: [parameter: 5, response: 3]

  @raw_schema %OpenApiSpex.Schema{
    type: :object,
    description: "Valhalla response, passed through unmodified (status and body)"
  }

  operation(:route,
    summary: "Raw Valhalla route passthrough (Valhalla /route)",
    description: """
    Hands the query string to Valhalla's /route and returns its status, body and
    content type untouched. The response is JSON unless the request asks Valhalla
    for another `format` (GPX, PBF). Use it for options /api/v1/route does not
    offer (alternates, via points, every costing option); use /api/v1/route for
    Atlas's stable route envelope.
    """,
    parameters: [
      parameter(
        :json,
        :query,
        :string,
        "A Valhalla /route request as JSON, exactly as Valhalla takes it (Valhalla rejects a request without it)",
        required: true
      )
    ],
    responses: %{
      200 =>
        response("Valhalla route (format follows the request)", "application/json", @raw_schema),
      400 => response("Valhalla's own error", "application/json", @raw_schema),
      503 => response("Valhalla unreachable", "application/json", Schemas.Error),
      504 =>
        response(
          "Valhalla did not answer or accept the connection in time",
          "application/json",
          Schemas.Error
        )
    }
  )

  # Only /route is mirrored. Matrix, isochrone and trace requests cost far more
  # than a route and need their own limits before they are opened.
  def route(conn, _params) do
    result = Passthrough.get({"VALHALLA", "http://localhost:8004"}, "/route", conn.query_string)
    send_upstream(conn, result, "Valhalla")
  end
end
