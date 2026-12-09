defmodule AtlasWeb.Api.V1.PhotonController do
  use AtlasWeb.Api.V1.BaseController

  alias Atlas.Maps.Upstream.PhotonPassthrough

  import OpenApiSpex.Operation, only: [response: 3]

  @raw_schema %OpenApiSpex.Schema{
    type: :object,
    description:
      "Photon response, passed through unmodified (GeoJSON FeatureCollection for api/structured/reverse)"
  }

  operation(:search,
    summary: "Raw Photon forward-geocode passthrough (Photon /api)",
    responses: %{200 => response("Photon GeoJSON", "application/json", @raw_schema)}
  )

  def search(conn, _params), do: passthrough(conn, :search)

  operation(:reverse,
    summary: "Raw Photon reverse-geocode passthrough (Photon /reverse)",
    responses: %{200 => response("Photon GeoJSON", "application/json", @raw_schema)}
  )

  def reverse(conn, _params), do: passthrough(conn, :reverse)

  operation(:structured,
    summary: "Raw Photon structured-search passthrough (Photon /structured)",
    responses: %{200 => response("Photon GeoJSON", "application/json", @raw_schema)}
  )

  def structured(conn, _params), do: passthrough(conn, :structured)

  operation(:status,
    summary: "Raw Photon status passthrough (Photon /status)",
    responses: %{200 => response("Photon status", "application/json", @raw_schema)}
  )

  def status(conn, _params), do: passthrough(conn, :status)

  defp passthrough(conn, action) do
    headers = for value <- get_req_header(conn, "accept-language"), do: {"accept-language", value}

    case PhotonPassthrough.forward(action, conn.query_string, headers) do
      {:ok, %{status: status, body: body}} ->
        conn
        |> put_resp_content_type("application/json")
        |> send_resp(status, body)

      {:error, exception} ->
        error(conn, :service_unavailable, "UPSTREAM_UNAVAILABLE", Exception.message(exception))
    end
  end
end
