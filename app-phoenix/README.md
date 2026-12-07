# Atlas

To start your Phoenix server:

* Run `npm --prefix assets ci` to install the PMTiles browser packages
* Run `mix setup` to install and setup dependencies
* Start Phoenix endpoint with `mix phx.server` or inside IEx with `iex -S mix phx.server`

Now you can visit [`localhost:4000`](http://localhost:4000) from your browser.

The Basemap settings tab lists completed `.pmtiles` files in `data/tiles/`. Select
one there, or enter its `/tiles/<filename>.pmtiles` URL. Atlas reads the archive
with HTTP range requests through Caddy and builds a Protomaps v4 MapLibre style
in the browser. Hosted MapLibre style JSON URLs continue to work directly.
Remote PMTiles URLs must support browser CORS and HTTP range requests.
Fonts and sprites for Protomaps styles ship with Atlas: `mix assets.setup`
(part of `mix setup` and the Docker build) fetches a pinned copy into
`priv/basemap/`, served at `/basemap`, so a downloaded map renders offline.

Ready to run in production? Please [check our deployment guides](https://hexdocs.pm/phoenix/deployment.html).

## Learn more

* Official website: https://www.phoenixframework.org/
* Guides: https://hexdocs.pm/phoenix/overview.html
* Docs: https://hexdocs.pm/phoenix
* Forum: https://elixirforum.com/c/phoenix-forum
* Source: https://github.com/phoenixframework/phoenix

## MOTIS and OTP mirrors

Transit clients reach the engine's own API through Atlas. A mirror path is the
engine path behind a fixed prefix, so a MOTIS or OTP client only swaps its base
URL. Query, body, status and content type pass through unchanged: no envelope,
no renaming, the engine's own errors.

| Atlas | Engine | Needs |
|---|---|---|
| `GET /api/v1/motis/api/v6/map/stops` | MOTIS `/api/v6/map/stops` | `TRANSIT_BACKEND=motis` |
| `GET /api/v1/motis/api/v6/map/trips` | MOTIS `/api/v6/map/trips` | `TRANSIT_BACKEND=motis` |
| `GET /api/v1/motis/api/v6/stoptimes` | MOTIS `/api/v6/stoptimes` | `TRANSIT_BACKEND=motis` |
| `GET /api/v1/motis/api/v6/trip` | MOTIS `/api/v6/trip` | `TRANSIT_BACKEND=motis` |
| `GET /api/v1/motis/api/v6/plan` | MOTIS `/api/v6/plan` | `TRANSIT_BACKEND=motis` |
| `POST /api/v1/otp/otp/gtfs/v1` | OTP GTFS GraphQL `/otp/gtfs/v1` | `TRANSIT_BACKEND=otp` |

The other engine's mirror answers 501. An engine that cannot be reached is a
503, one that does not answer in time a 504. `map/stops` and `map/trips` refuse
a `min`/`max` area over 0.5° per side or 0.04 square degrees with 422; MOTIS
answers everything else itself, including its 422 "too many trips" for a dense
area. Other MOTIS and OTP paths are not mirrored.

MOTIS 2.11.2 quirks the client now handles: send `time` in whole seconds, and
for a rail platform board ask for `radius=1&exactRadius=true` and keep the
`stopTimes` whose `place.stopId` matches.

### Live departure timetables

Departure boards (`stoptimes`) carry MOTIS's scheduled and predicted times, realtime flags, cancellations, and scheduled/current platforms, and are sent with `Cache-Control: no-store`. Live predictions require matching static GTFS and GTFS-Realtime feeds.

Keep connected timetables current using the transport sources refresh action and optional daily automatic refresh. If MOTIS logs many `trip_resolve_error` events, refresh static GTFS before troubleshooting live predictions. Set `HOST_PROJECT_DIR` in the project `.env` to the absolute **Atlas backend checkout** path, then recreate the app service after changing it. An incorrect path can select an empty Compose project; restart commands now report missing containers as errors. A timetable download only takes effect after the transit engine restarts and finishes importing.

## Mobile transport API

Atlas exposes a bounded map and timetable API for clients using MOTIS with
imported timetable feeds. Responses use the Atlas `{data, meta}` envelope.
The MOTIS and OTP engine mirrors still serve their upstream contracts.

| GET path | Query | Contents of `data` |
| --- | --- | --- |
| `/api/v1/transport/stops` | `bbox=west,south,east,north` | Up to 1,000 MOTIS platform stops |
| `/api/v1/transport/lines` | `bbox`, optional `zoom` (11–18, default 14) | Up to 600 distinct service shapes for the next hour, encoded as polyline5 |
| `/api/v1/transport/departures` | `stop_id` | `place` and up to 20 departures at the exact platform, with scheduled and realtime fields when supplied by MOTIS |
| `/api/v1/transport/trip` | `trip_id` | MOTIS trip details and legs with intermediate stops |

A bounding box must be ordered and cover at most 0.04 square degrees, with
neither side longer than 0.5 degrees. A capped response sets
`meta.truncated`. When MOTIS refuses a dense trip query, `lines` returns an
empty array with `meta.truncated` and `meta.zoom_in` set. Stop and trip IDs
are opaque and must be URL encoded. Departure responses use
`Cache-Control: no-store`. `meta.timestamp` is the response timestamp.
Installations using OTP return HTTP 501 for these four endpoints.
