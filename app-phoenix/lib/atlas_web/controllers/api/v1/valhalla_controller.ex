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
    parameters: [
      parameter(
        :json,
        :query,
        :string,
        "A Valhalla /route request as JSON, exactly as Valhalla takes it",
        required: true
      )
    ],
    responses: %{
      200 => response("Valhalla route", "application/json", @raw_schema),
      400 => response("Valhalla's own error", "application/json", @raw_schema),
      503 => response("Valhalla unreachable", "application/json", Schemas.Error),
      504 => response("Valhalla did not answer in time", "application/json", Schemas.Error)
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
