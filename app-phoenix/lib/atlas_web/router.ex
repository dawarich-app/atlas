defmodule AtlasWeb.Router do
  use AtlasWeb, :router

  pipeline :api do
    plug :accepts, ["json"]
    plug OpenApiSpex.Plug.PutApiSpec, module: AtlasWeb.ApiSpec
  end

  # Raw upstream mirrors answer in the upstream's own format (GPX, PBF), so a
  # client may ask for it; no JSON-only Accept check.
  pipeline :api_raw do
    plug OpenApiSpex.Plug.PutApiSpec, module: AtlasWeb.ApiSpec
  end

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {AtlasWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
  end

  pipeline :admin_auth do
    plug AtlasWeb.Plugs.AdminAuth
  end

  scope "/api/v1", AtlasWeb.Api.V1 do
    pipe_through :api

    get "/search", SearchController, :index
    get "/reverse", ReverseController, :show
    post "/reverse/batch", ReverseController, :batch
    get "/route", RouteController, :show
    post "/map-match", MapMatchController, :create
    get "/transit", TransitController, :show
    get "/whats-here", WhatsHereController, :index
    get "/pois", PoisController, :index
    get "/pois/categories", PoisController, :categories
    get "/geocode", GeocodeController, :index

    # Phoenix's debug dispatch log includes all parsed geocoding parameters.
    get "/photon/api", PhotonController, :search, log: false
    get "/photon/reverse", PhotonController, :reverse, log: false
    get "/photon/structured", PhotonController, :structured, log: false
    get "/photon/status", PhotonController, :status

    get "/version", VersionController, :show
    get "/health", HealthController, :show
    get "/auto-updates", AutoUpdatesController, :show
    get "/coverage", CoverageController, :show
  end

  scope "/api/v1", AtlasWeb.Api.V1 do
    pipe_through :api_raw

    get "/nominatim/search", NominatimController, :search
    get "/nominatim/reverse", NominatimController, :reverse
    get "/nominatim/lookup", NominatimController, :lookup
    get "/nominatim/status", NominatimController, :status

    get "/valhalla/route", ValhallaController, :route

    # Mirror path = upstream path, so a MOTIS or OTP client only swaps its base URL.
    get "/motis/api/v6/map/stops", MotisController, :stops
    get "/motis/api/v6/map/trips", MotisController, :trips
    get "/motis/api/v6/stoptimes", MotisController, :stoptimes
    get "/motis/api/v6/trip", MotisController, :trip
    get "/motis/api/v6/plan", MotisController, :plan
    post "/otp/otp/gtfs/v1", OtpController, :graphql
  end

  scope "/api" do
    pipe_through :api
    get "/v1/openapi.json", OpenApiSpex.Plug.RenderSpec, []
  end

  scope "/", AtlasWeb do
    pipe_through :browser
    live "/", MapLive, :index
    live "/setup", SetupLive, :index
    live "/transport-data", TransitSourcesLive, :index
    get "/static_map", StaticMapController, :show
  end

  scope "/internal/geodata", AtlasWeb do
    pipe_through :api
    get "/schedule", GeodataController, :show
    post "/schedule", GeodataController, :ack
  end

  scope "/admin", AtlasWeb.Admin, as: :admin do
    pipe_through [:browser, :admin_auth]

    live_session :admin, layout: {AtlasWeb.Layouts, :admin} do
      live "/geodata", GeodataLive, :index
      live "/services", ServicesLive, :index
      live "/services/:name/logs", ServiceLogsLive, :show
      live "/regions", RegionsLive, :index
      live "/tiles", TilesLive, :index
      live "/apply", ApplyLive, :index
    end

    get "/tiles.json", TilesController, :show
    post "/tiles.json", TilesController, :update
    patch "/tiles.json", TilesController, :update
    post "/regions.json", RegionsController, :update
    patch "/regions.json", RegionsController, :update
  end

  scope "/", AtlasWeb do
    get "/up", HealthController, :show
  end
end
