defmodule AtlasWeb.ApiSpecTest do
  use AtlasWeb.ConnCase, async: false

  test "GET /api/v1/openapi.json returns a valid OpenAPI document", %{conn: conn} do
    spec = conn |> get(~p"/api/v1/openapi.json") |> json_response(200)

    assert spec["openapi"]
    assert spec["info"]["title"] == "Dawarich Atlas API"
    assert is_map(spec["paths"]["/api/v1/search"])
    assert is_map(spec["paths"]["/api/v1/reverse"])
    assert is_map(spec["paths"]["/api/v1/route"])
    assert is_map(spec["paths"]["/api/v1/transit"])
    assert is_map(spec["paths"]["/api/v1/whats-here"])
    assert is_map(spec["paths"]["/api/v1/pois"])
    assert is_map(spec["paths"]["/api/v1/pois/categories"])
    assert is_map(spec["paths"]["/api/v1/geocode"])
    assert is_map(spec["paths"]["/api/v1/coverage"])

    assert get_in(spec, [
             "paths",
             "/api/v1/coverage",
             "get",
             "responses",
             "200",
             "content",
             "application/json",
             "schema",
             "$ref"
           ]) == "#/components/schemas/CoverageResponse"

    for action <- ~w(search reverse lookup status) do
      operation = spec["paths"]["/api/v1/nominatim/#{action}"]["get"]
      assert operation["responses"]["200"]
      assert operation["responses"]["501"]
    end

    caps = spec["components"]["schemas"]["CoverageData"]["properties"]["capabilities"]
    assert caps["properties"]["nominatim"]["$ref"] == "#/components/schemas/CoverageCapability"
    refute "nominatim" in caps["required"]

    coverage = spec["components"]["schemas"]["CoverageCapability"]

    assert coverage["required"] ==
             ~w(available coverage_status datasets note regions service status)

    assert coverage["properties"]["coverage_status"]["enum"] == ~w(known unknown)
    assert coverage["properties"]["status"]["enum"] == ~w(up down starting)

    assert get_in(spec, [
             "components",
             "schemas",
             "CoverageResponse",
             "properties",
             "meta",
             "properties",
             "timestamp",
             "format"
           ]) == "date-time"
  end

  test "Nominatim documents native XML, GeoJSON and JSON variants", %{conn: conn} do
    spec = conn |> get(~p"/api/v1/openapi.json") |> json_response(200)

    for action <- ~w(search reverse lookup) do
      formats = spec["paths"]["/api/v1/nominatim/#{action}"]["get"]["responses"]["200"]["content"]
      assert formats["text/xml"]["schema"]["type"] == "string"
      assert formats["application/geo+json"]["schema"]["type"] == "object"
      json = formats["application/json"]["schema"]

      if action == "reverse" do
        assert json["type"] == "object"
      else
        assert Enum.map(json["oneOf"], & &1["type"]) == ["array", "object"]
      end
    end
  end

  test "Place schema documents the canonical geocoding fields" do
    schema = AtlasWeb.Schemas.Place.schema()
    props = schema.properties
    assert Map.has_key?(props, :address)
    assert Map.has_key?(props, :match_type)
    assert Map.has_key?(props, :confidence)
    assert Map.has_key?(props, :coords)
  end

  test "the full OpenAPI spec still assembles without error" do
    assert %OpenApiSpex.OpenApi{} = AtlasWeb.ApiSpec.spec()
  end
end
