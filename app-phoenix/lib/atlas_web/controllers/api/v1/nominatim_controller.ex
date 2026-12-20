defmodule AtlasWeb.Api.V1.NominatimController do
  @moduledoc "Read-only mirror of a separately managed Nominatim instance."
  use AtlasWeb.Api.V1.BaseController

  alias Atlas.Maps.Upstream.Passthrough
  alias Atlas.Settings
  alias AtlasWeb.Schemas
  alias OpenApiSpex.{MediaType, Response, Schema}

  import OpenApiSpex.Operation, only: [parameter: 5, response: 3]

  @errors %{
    400 =>
      response("Invalid query parameters", "application/json", %Schema{
        type: :object
      }),
    501 => response("Nominatim disabled", "application/json", Schemas.Error),
    503 => response("Nominatim unreachable", "application/json", Schemas.Error),
    504 => response("Nominatim timeout", "application/json", Schemas.Error)
  }
  @object %Schema{type: :object}
  @formats %{
    "text/xml" => %MediaType{schema: %Schema{type: :string}},
    "application/geo+json" => %MediaType{schema: @object}
  }
  @collection %Schema{
    description: "An array for json/jsonv2 or a FeatureCollection for geojson/geocodejson",
    oneOf: [%Schema{type: :array, items: @object}, @object]
  }
  @results Map.put(@errors, 200, %Response{
             description: "Nominatim results",
             content: Map.put(@formats, "application/json", %MediaType{schema: @collection})
           })
  @format parameter(
            :format,
            :query,
            :string,
            "Native format: json, jsonv2, geojson, geocodejson or xml",
            required: false
          )
  @note "Native query options, status, content type and body. Accept-Language is forwarded. Debug output and JSONP are disabled."

  operation(:search,
    summary: "Search Nominatim by free text or structured address",
    description: @note,
    parameters: [
      parameter(
        :q,
        :query,
        :string,
        "Free text, or omit and use structured fields such as street and city",
        required: false
      ),
      @format
    ],
    responses: @results
  )

  operation(:reverse,
    summary: "Reverse geocode coordinates with Nominatim",
    description: @note,
    parameters: [
      parameter(:lat, :query, :number, "Latitude", required: true),
      parameter(:lon, :query, :number, "Longitude", required: true),
      @format
    ],
    responses:
      Map.put(@errors, 200, %Response{
        description: "Nominatim result",
        content: Map.put(@formats, "application/json", %MediaType{schema: @object})
      })
  )

  operation(:lookup,
    summary: "Look up OpenStreetMap objects by ID in Nominatim",
    description: @note,
    parameters: [
      parameter(:osm_ids, :query, :string, "Comma-separated OSM IDs prefixed with N, W or R",
        required: true
      ),
      @format
    ],
    responses: @results
  )

  operation(:status,
    summary: "Read Nominatim database status and last update",
    parameters: [parameter(:format, :query, :string, "text (default) or json", required: false)],
    responses:
      Map.put(@errors, 200, %Response{
        description: "Nominatim status",
        content: %{
          "text/plain" => %MediaType{schema: %Schema{type: :string}},
          "application/json" => %MediaType{schema: %Schema{type: :object}}
        }
      })
  )

  def search(conn, _params), do: forward(conn, "/search")
  def reverse(conn, _params), do: forward(conn, "/reverse")
  def lookup(conn, _params), do: forward(conn, "/lookup")
  def status(conn, _params), do: forward(conn, "/status")

  defp forward(conn, path) do
    url = Settings.nominatim_url()

    cond do
      is_nil(url) ->
        error(conn, :not_implemented, "NOMINATIM_DISABLED", "Nominatim is not configured.")

      Enum.any?(~w(debug json_callback), &Map.has_key?(conn.query_params, &1)) ->
        error(conn, :bad_request, "INVALID_PARAMETER", "Debug output and JSONP are disabled.")

      true ->
        headers =
          for value <- get_req_header(conn, "accept-language"), do: {"accept-language", value}

        result =
          Passthrough.get("NOMINATIM", path, conn.query_string,
            base_url: url,
            headers: headers,
            redirect: false
          )

        conn
        |> put_resp_header("vary", "Accept-Language")
        |> send_upstream(result, "Nominatim")
    end
  end
end
