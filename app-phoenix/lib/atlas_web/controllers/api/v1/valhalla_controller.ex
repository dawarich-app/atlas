defmodule AtlasWeb.Api.V1.ValhallaController do
  use AtlasWeb.Api.V1.BaseController

  alias Atlas.Maps.Upstream.ValhallaPassthrough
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

  def route(conn, _params) do
    case ValhallaPassthrough.forward(:route, conn.query_string) do
      # Valhalla's own content type: GPX, PBF and plain-text errors are not JSON.
      {:ok, %{status: status, body: body, content_type: content_type}} ->
        conn
        |> put_resp_header("content-type", content_type || "application/json; charset=utf-8")
        |> send_resp(status, body)

      # Fixed messages: the exception text can name Valhalla's internal host.
      {:error, %Req.TransportError{reason: :timeout}} ->
        error(conn, :gateway_timeout, "UPSTREAM_TIMEOUT", "Valhalla did not answer in time.")

      {:error, _exception} ->
        error(conn, :service_unavailable, "UPSTREAM_UNAVAILABLE", "Valhalla is unreachable.")
    end
  end
end
