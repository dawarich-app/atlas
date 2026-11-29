import { Protocol } from "pmtiles"
import { layers, namedTheme } from "protomaps-themes-base"

// Fonts and sprites ship with Atlas (priv/basemap, served at /basemap) so a
// downloaded map keeps working without internet. MapLibre needs absolute URLs.
const ASSETS = "/basemap"
const ATTRIBUTION = '<a href="https://protomaps.com">Protomaps</a> © <a href="https://openstreetmap.org">OpenStreetMap</a>'
const FLAVORS = new Set(["light", "dark", "grayscale", "white", "black"])

export const OSM_RASTER_FALLBACK = {
  version: 8,
  sources: {
    osm: {
      type: "raster",
      tiles: ["https://tile.openstreetmap.org/{z}/{x}/{y}.png"],
      tileSize: 256,
      attribution: "© OpenStreetMap contributors"
    }
  },
  layers: [{ id: "osm", type: "raster", source: "osm" }]
}

// The protocol is global to this MapLibre instance, not to a map or LiveView hook.
const registeredWith = new WeakSet()

export function registerPmtiles(maplibregl) {
  if (!registeredWith.has(maplibregl)) {
    maplibregl.addProtocol("pmtiles", new Protocol().tile)
    registeredWith.add(maplibregl)
  }
}

export function buildBasemapStyle(url, theme = "light", origin = globalThis.location?.origin ?? "") {
  if (!url) return OSM_RASTER_FALLBACK
  if (!isPmtilesUrl(url)) return url

  const flavor = protomapsFlavor(theme)
  return {
    version: 8,
    glyphs: `${origin}${ASSETS}/fonts/{fontstack}/{range}.pbf`,
    sprite: `${origin}${ASSETS}/sprites/v4/${flavor}`,
    sources: {
      protomaps: {
        type: "vector",
        url: url.startsWith("pmtiles://") ? url : `pmtiles://${url}`,
        attribution: ATTRIBUTION
      }
    },
    layers: layers("protomaps", namedTheme(flavor), { lang: "en" })
  }
}

// Identifies the style buildBasemapStyle returns: the theme only changes PMTiles styles.
export function basemapStyleKey(url, theme) {
  if (!url) return "osm-raster"
  return isPmtilesUrl(url) ? `${url}|${protomapsFlavor(theme)}` : url
}

function isPmtilesUrl(url) {
  return url.startsWith("pmtiles://") || /\.pmtiles(?:[?#].*)?$/i.test(url)
}

function protomapsFlavor(theme) {
  if (FLAVORS.has(theme)) return theme
  return typeof theme === "string" && (theme.endsWith("dark") || theme === "bunker-brutalist")
    ? "dark" : "light"
}
