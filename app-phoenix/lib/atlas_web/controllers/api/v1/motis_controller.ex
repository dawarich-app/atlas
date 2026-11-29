defmodule AtlasWeb.Api.V1.MotisController do
  @moduledoc """
  Raw MOTIS mirror: `/api/v1/motis` + a MOTIS path reaches the same MOTIS path,
  so a MOTIS client only needs a different base URL. Query, status, body and
  content type pass through untouched. Only the read paths below are mirrored.
  """
  use AtlasWeb.Api.V1.BaseController

  alias Atlas.Maps.Upstream.Passthrough
  alias AtlasWeb.Schemas

  import OpenApiSpex.Operation, only: [response: 3]

  plug :require_transit_backend, "motis"

  @service {"MOTIS", "http://localhost:8081"}
  @raw %OpenApiSpex.Schema{
    type: :object,
    description: "MOTIS response, passed through unmodified"
  }
  @responses %{
    200 => response("MOTIS's answer", "application/json", @raw),
    400 => response("MOTIS's own error", "application/json", @raw),
    422 => response("Map area larger than a city", "application/json", Schemas.Error),
    501 => response("MOTIS is not the transit backend", "application/json", Schemas.Error),
    503 => response("MOTIS unreachable", "application/json", Schemas.Error),
    504 => response("MOTIS did not answer in time", "application/json", Schemas.Error)
  }
  @note """
  Takes MOTIS's own query parameters and returns MOTIS's answer as it is (see the
  MOTIS OpenAPI). MOTIS 2.11.2 misreads fractional timestamps: send whole seconds.
  """

  operation(:stops,
    summary: "MOTIS /api/v6/map/stops",
    description:
      @note <> "`min`/`max` (lat,lon) may span at most 0.5° per side and 0.04 square degrees.",
    responses: @responses
  )

  operation(:trips,
    summary: "MOTIS /api/v6/map/trips",
    description:
      @note <> "`min`/`max` (lat,lon) may span at most 0.5° per side and 0.04 square degrees.",
    responses: @responses
  )

  operation(:stoptimes,
    summary: "MOTIS /api/v6/stoptimes (never cached)",
    description:
      @note <>
        "MOTIS 2.11.2 can omit a rail platform at radius 0; ask for `radius=1&exactRadius=true` and keep the entries whose `place.stopId` matches.",
    responses: @responses
  )

  operation(:trip, summary: "MOTIS /api/v6/trip", description: @note, responses: @responses)
  operation(:plan, summary: "MOTIS /api/v6/plan", description: @note, responses: @responses)

  def stops(conn, params), do: map_layer(conn, params, "/api/v6/map/stops")
  def trips(conn, params), do: map_layer(conn, params, "/api/v6/map/trips")

  def stoptimes(conn, _params),
    do: conn |> put_resp_header("cache-control", "no-store") |> forward("/api/v6/stoptimes")

  def trip(conn, _params), do: forward(conn, "/api/v6/trip")
  def plan(conn, _params), do: forward(conn, "/api/v6/plan")

  defp forward(conn, path),
    do: send_upstream(conn, Passthrough.get(@service, path, conn.query_string), "MOTIS")

  # A country-sized map request returns every stop or shape in it; refuse it
  # without touching what MOTIS would answer for a city-sized one.
  defp map_layer(conn, params, path) do
    if too_wide?(params["min"], params["max"]),
      do:
        validation_error(conn, "Zoom in to a local map area", %{
          param: "min,max",
          max_side_degrees: 0.5,
          max_square_degrees: 0.04
        }),
      else: forward(conn, path)
  end

  defp too_wide?(min, max) do
    with [s, w] <- coords(min), [n, e] <- coords(max) do
      # Rounded: 52.6 - 52.4 is 0.20000000000000284, which would refuse the limit itself.
      {height, width} = {Float.round(abs(n - s), 9), Float.round(abs(e - w), 9)}
      height > 0.5 or width > 0.5 or Float.round(height * width, 9) > 0.04
    else
      # MOTIS answers a missing or malformed area itself.
      _ -> false
    end
  end

  defp coords(value) when is_binary(value) do
    value
    |> String.split(",")
    |> Enum.map(&Float.parse/1)
    |> Enum.map(fn
      {number, ""} -> number
      _ -> nil
    end)
    |> then(&if(length(&1) == 2 and nil not in &1, do: &1))
  end

  defp coords(_), do: nil
end
