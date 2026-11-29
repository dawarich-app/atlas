defmodule AtlasWeb.Api.V1.OtpController do
  @moduledoc """
  Raw OpenTripPlanner mirror: `/api/v1/otp` + an OTP path reaches the same OTP
  path. Only the GTFS GraphQL API is mirrored; status, body and content type
  pass through untouched, GraphQL `errors` included.
  """
  use AtlasWeb.Api.V1.BaseController

  alias Atlas.Maps.Upstream.Passthrough
  alias AtlasWeb.Schemas

  import OpenApiSpex.Operation, only: [response: 3]

  plug :require_transit_backend, "otp"

  @raw %OpenApiSpex.Schema{type: :object, description: "OTP response, passed through unmodified"}

  operation(:graphql,
    summary: "OTP GTFS GraphQL API (/otp/gtfs/v1)",
    description:
      "Takes an OTP GraphQL request (application/json or application/graphql) and returns OTP's answer as it is.",
    responses: %{
      200 => response("OTP's answer, GraphQL errors included", "application/json", @raw),
      501 => response("OTP is not the transit backend", "application/json", Schemas.Error),
      503 => response("OTP unreachable", "application/json", Schemas.Error),
      504 => response("OTP did not answer in time", "application/json", Schemas.Error)
    }
  )

  def graphql(conn, _params) do
    type = conn |> get_req_header("content-type") |> List.first() || "application/json"
    {body, conn} = request_body(conn)
    result = Passthrough.post({"OTP", "http://localhost:8080"}, "/otp/gtfs/v1", body, type)
    send_upstream(conn, result, "OTP")
  end

  # Plug.Parsers has already consumed a JSON body; re-encoding it is the same
  # GraphQL request. Other types (application/graphql) are still unread.
  defp request_body(conn) do
    case read_body(conn) do
      {:ok, raw, conn} when raw != "" -> {raw, conn}
      {_, _, conn} -> {Jason.encode!(Map.get(conn.body_params, "_json", conn.body_params)), conn}
    end
  end
end
