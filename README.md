# Dawarich Atlas

A local-first, self-hostable maps stack. Built on OpenStreetMap data and FOSS components, designed to run on hardware you control with zero outbound API calls at runtime.

Atlas is the maps engine that powers Dawarich, packaged so it stands on its own — install it on your own box, plug your own clients into the API.

Map search loads matches across the installed Photon dataset and groups them into
numbered clusters. Zoom or click a cluster to explore; **Show all** fits the full
result set. See [search behavior and limits](https://atlas.dawarich.app/docs/search).

## Screenshots

| Search | Routing |
|---|---|
| ![Search panel with Photon results over MapLibre](images/atlas-search.png) | ![Routing panel with Valhalla directions](images/atlas-routing.png) |
| **POIs** | **Settings** |
| ![POI category picker over Overpass results](images/atlas-pois.png) | ![Admin Settings tab: regions, services, basemap](images/atlas-settings.png) |

## Quickstart

```bash
git clone https://github.com/dawarich-app/atlas.git
cd atlas
docker compose up -d
```

That's it — no `.env` file required. The app auto-generates a `SECRET_KEY_BASE` on first boot (persisted to `data/app/.secret_key_base`) and stores its data in a local SQLite file under `data/app/`.

Two knobs you may need:

**`DOCKER_GID`** — the in-app control plane talks to the host docker socket as
the `nobody` user via this supplementary group (default `999`). If the Settings
panel shows a "Control plane degraded" banner, set it to the socket's group and
recreate the container:

```bash
# Linux
echo "DOCKER_GID=$(stat -c %g /var/run/docker.sock)" >> .env
# macOS (OrbStack / Docker Desktop) — the socket maps as gid 0
echo "DOCKER_GID=0" >> .env
docker compose up -d app
```

**`PUID` / `PGID`** — the uid:gid Atlas runs as, and the owner it gives its own
data directories on boot: `./data/app` plus the region dirs `./data/{osm,gtfs,otp,tiles}`
(default `65534:65534`, i.e. `nobody`). Other services under `./data` keep their
own ownership — `whosonfirst`, for instance, runs as `${UID:-1001}`.

On a NAS the appdata share usually belongs to someone else — Unraid uses
`99:100`, Synology and QNAP differ — and Atlas will refuse to start with a
message naming the directories rather than looping on "Permission denied". Set
them to the share's owner:

```bash
stat -c '%u %g' ./data/app      # whoever owns it on the host
printf 'PUID=99\nPGID=100\n' >> .env
docker compose up -d app
```

Visit [http://localhost:8484](http://localhost:8484). The map page is live as soon as Caddy and Atlas come up. Open the **Settings** tab in the side panel to toggle Search / Routing / POIs / Transit and pick the active region. Save & apply — the app downloads the region data, merges it with osmium, and restarts the ingest services, with live progress in the panel.

To pin a specific region preset up front (instead of picking in the UI), copy one into `.env` before booting:

```bash
cp regions/berlin.env .env
docker compose up -d
```

See [`.env.example`](./.env.example) for the optional overrides (custom `SECRET_KEY_BASE`, external Postgres via `DATABASE_URL`, admin credentials, basemap URL).

City scale boots in minutes; country takes hours of background ingest; planet takes days.

**[Full walkthrough →](https://atlas.dawarich.app/docs/quickstart)**

## Optional Nominatim API

Photon continues to serve map search and the existing geocoding endpoints.
Nominatim has its own API and is off by default.

### Install from Settings

Use the full Compose stack with a matching Atlas app, Compose file and
`scripts/nominatim/start.sh`. The app needs access to the Docker socket.
Leave `NOMINATIM_URL` empty.

1. Open **Settings → Services → Address search** and enable **Nominatim**.
2. Select **Choose regions**. Pick one or more regions in the shared **Region**
   tab. Start with a small area. Imports can take hours and require substantial
   RAM and SSD space beyond the download size.
3. Review the selection and click **Apply changes**. Check progress in
   **Region** and the Nominatim logs in **Services**. Verify that
   `/api/v1/nominatim/status?format=json` returns numeric `status` equal to 0
   and test a search inside the selected area.

Installing with an unchanged selection runs only the Nominatim import.
Changing the shared selection also affects other enabled regional services.
Atlas stages the selected or merged PBF at `data/osm/nominatim.osm.pbf`.
Coverage describes that input. Check readiness separately. Atlas reuses
cached extracts and does not configure incremental replication.

The dedicated `nominatim-db` Docker volume persists across stops and container
recreation. On startup the wrapper checks the PBF digest and reuses a completed
import when the content matches. Changed data triggers a full in-place rebuild.
The previous local database is replaced and the API is unavailable during import.
Atlas checks single extracts with Osmium before staging. If a merge fails,
Atlas checks each source and moves rejected files aside with an `.invalid`
suffix. Check free space and logs, then use **Retry import** in Services
for the last applied selection. A failed preparation retries the affected
services together while Atlas is running.
Disabled regional services prepare skipped inputs when enabled later. Disabling
Nominatim or clearing the selection keeps the data. Avoid `docker compose down -v`
if you want to keep the database. Set `NOMINATIM_THREADS` to adjust the import
worker count (default 2).

### Use an external server

Set `NOMINATIM_URL` to a trusted root URL reachable from the Atlas app
and recreate the app. A configured URL takes precedence and hides local
installation controls. Turn off the local instance before switching to an
external server. The minimal Dokploy stack supports external servers only.

### API examples

Clients can use `/api/v1/nominatim` as their Nominatim base URL. For a dataset
covering Berlin, try these GET requests against Atlas.

| Path | Example query |
| --- | --- |
| `/api/v1/nominatim/search` | `?q=Berlin&format=jsonv2&addressdetails=1` |
| `/api/v1/nominatim/reverse` | `?lat=52.52&lon=13.405&zoom=10&format=geojson` |
| `/api/v1/nominatim/lookup` | `?osm_ids=R62422&format=json&polygon_geojson=1` |
| `/api/v1/nominatim/status` | `?format=json` |

Atlas forwards native query parameters and `Accept-Language`, and returns the
upstream status, content type and body. Debug output and JSONP are disabled.
Keep credentials out of query strings. The mirror does not forward client
cookies or authorization headers and does not follow redirects.

With neither a managed instance enabled nor a valid external URL, the routes
return 501 and health and coverage omit Nominatim. A connection failure returns 503 and a timeout returns 504.
See [Nominatim deployment and verification](DEPLOY-DOKPLOY.md#optional-nominatim)
for health checks, region labels and timeouts.

## Documentation

Every operational topic has a dedicated page on the website. The README is intentionally thin — anything that's not in the table below lives there.

| Topic | Where to read |
|---|---|
| What it is, capability list, response envelope | [Introduction](https://atlas.dawarich.app/docs/) |
| Clone → boot → data layers, admin panel auth, offline basemap | [Quickstart](https://atlas.dawarich.app/docs/quickstart) |
| First-run features, data selection and installation progress | [Setup wizard](https://atlas.dawarich.app/docs/setup-wizard) |
| Search areas, category filters, clusters and completeness | [Search and places](https://atlas.dawarich.app/docs/search) |
| Endpoints, journey times and transport details | [Directions](https://atlas.dawarich.app/docs/directions) |
| MOTIS / OTP selection and GTFS / GTFS-RT sources | [Transit engines](https://atlas.dawarich.app/docs/transit-engines) · [Transport data](https://atlas.dawarich.app/docs/transport-data) |
| Version upgrades, backups and rollback | [Upgrading](https://atlas.dawarich.app/docs/upgrading) |
| Design principles, tech stack, topology, Go sidecar, Nominatim decision | [Architecture](https://atlas.dawarich.app/docs/architecture) |
| Region presets, multi-region auto-merge, scaling tables (Germany / France / USA / planet) | [Regions](https://atlas.dawarich.app/docs/regions) |
| Compose profiles, graceful degradation, ports | [Compose profiles](https://atlas.dawarich.app/docs/compose-profiles) |
| Full OpenAPI spec (Redoc-rendered) | [Public API](https://atlas.dawarich.app/api/v1/) · [Admin API](https://atlas.dawarich.app/api/admin/) |

Docs source: [`dawarich-app/atlas-website`](https://github.com/dawarich-app/atlas-website).

## CI / images

The app is the Phoenix application in [`app-phoenix/`](app-phoenix/). It serves
the map UI, admin Settings, the public + admin JSON APIs, and the control plane
(the former Go `atlas-control` sidecar is absorbed into it — Phoenix execs
`docker compose` against the host daemon directly). CI runs on GitHub Actions
(`.github/workflows/`):

| Job | Trigger | Output |
|---|---|---|
| `test-phoenix` | push / PR touching `app-phoenix/**` | `mix test --include parity` (incl. byte-diff parity gate against the Rails goldens) + `credo` |
| `test-config` | push / PR touching deployment files or bootstrap scripts | Deployment, Placeholder bootstrap and release-note checks |
| `build-app` | published release or manual dispatch on its tag, after tests pass | `ghcr.io/dawarich-app/atlas/app:0.6.1`, `:0.6`, `:latest`, `:sha-<sha>` (amd64+arm64) |
| `test-rails` | push / PR touching `app/**` | RSpec — the legacy Rails app (`app/`) is retained only as the parity reference for the golden capture; it is no longer built or shipped |

Compose defaults consume the `app` tag directly — `docker compose up -d` against a fresh checkout pulls from GHCR with no auth.

`latest` tracks stable releases. A push to `main` alone does not publish a GHCR
image. A dated version at the top of `CHANGELOG.md` triggers the release workflow;
it verifies the version against `mix.exs` and runs Phoenix and deployment tests
before tagging. An `Unreleased` section does not publish anything.

See [upgrading and rolling back](https://atlas.dawarich.app/docs/upgrading) before moving an existing
installation to 0.6.1. Update the checkout as well as the image: Compose and
the Placeholder startup script are part of the release.

Override the image when iterating locally:

```bash
APP_IMAGE=atlas-app:dev docker compose build app
APP_IMAGE=atlas-app:dev APP_PULL_POLICY=never docker compose up -d
```

## External data schedules

Use `GET /api/v1/auto-updates` to see update schedules and the last known
version of each dataset. [Geodata schedules](docs/geodata-schedules.md)
describes the response, optional admin editor and worker protocol.

## Development

- Phoenix app (the shipped app): [`app-phoenix/README.md`](app-phoenix/README.md)
- Legacy Rails app (parity reference only): [`app/README.md`](app/README.md)

End-user documentation source lives in the separate [atlas-website repo](https://github.com/dawarich-app/atlas-website) — open PRs against the docs there.

## License

Dawarich Atlas is licensed under the **GNU Affero General Public License v3.0** ([LICENSE](./LICENSE)) — the same license as Dawarich. Anyone running Atlas as a service must publish their modifications under the same license.

Upstream components retain their own licenses: OSM data is ODbL; Protomaps and MapLibre are BSD-3; Valhalla is MIT; Photon, Overpass and OpenTripPlanner are LGPL-3.0 or AGPL-3.0; Rails is MIT.
