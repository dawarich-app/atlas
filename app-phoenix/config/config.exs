# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

# General application configuration
import Config

db_adapter =
  case System.get_env("ATLAS_DB_ADAPTER") do
    adapter when adapter in ["postgres", "postgresql"] -> Ecto.Adapters.Postgres
    _ -> Ecto.Adapters.SQLite3
  end

config :atlas, Atlas.Repo, adapter: db_adapter

config :atlas,
  ecto_repos: [Atlas.Repo],
  generators: [timestamp_type: :utc_datetime]

# Configure the endpoint
config :atlas, AtlasWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [json: AtlasWeb.ErrorJSON],
    layout: false
  ],
  pubsub_server: Atlas.PubSub,
  live_view: [signing_salt: "+lQC8pXJ"]

# Configure Elixir's Logger
config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id]

# Use Jason for JSON parsing in Phoenix
config :phoenix, :json_library, Jason

# Configure esbuild (the version is required)
config :esbuild,
  version: "0.21.5",
  atlas: [
    args:
      ~w(js/app.js js/static_map.js --bundle --target=es2022 --outdir=../priv/static/assets --external:/fonts/* --external:/images/*),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => Path.expand("../deps", __DIR__)}
  ]

# Configure tailwind (the version is required)
config :tailwind,
  version: "4.0.9",
  atlas: [
    args: ~w(--input=css/app.css --output=../priv/static/assets/app.css),
    cd: Path.expand("../assets", __DIR__)
  ]

# Oban — background jobs (auto-update scan cron + per-service update jobs).
transit_refresh_cron = "0 3 * * *"
config :atlas, :transit_refresh_cron, transit_refresh_cron

config :atlas, Oban,
  repo: Atlas.Repo,
  engine: Oban.Engines.Lite,
  queues: [default: 10, control: 5],
  plugins: [
    Oban.Plugins.Pruner,
    {Oban.Plugins.Cron,
     crontab: [
       {"* * * * *", Atlas.Control.Jobs.AutoUpdateScan},
       {transit_refresh_cron, Atlas.Control.Jobs.RefreshTransitSources}
     ]}
  ]

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
import_config "#{config_env()}.exs"
