import assert from "node:assert/strict"
import test from "node:test"
import { basemapStyleKey, buildBasemapStyle, registerPmtiles, OSM_RASTER_FALLBACK } from "./basemap.js"

test("PMTiles archives become MapLibre styles with a protocol vector source", () => {
  for (const url of ["/tiles/20261030.pmtiles", "https://example.com/planet.pmtiles?token=abc", "pmtiles:///tiles/planet.pmtiles"]) {
    const style = buildBasemapStyle(url, "atlas-dark")
    assert.equal(style.version, 8)
    assert.equal(style.sources.protomaps.type, "vector")
    assert.equal(style.sources.protomaps.url, url.startsWith("pmtiles://") ? url : `pmtiles://${url}`)
    assert.ok(style.sprite.endsWith("/basemap/sprites/v4/dark"))
    assert.ok(style.layers.length > 20)
    assert.ok(style.layers.some(layer => layer["source-layer"]))
  }
})

test("every Protomaps flavor gets real colors, labels and assets from the Atlas origin", () => {
  const origin = "http://atlas.local:8484"
  for (const theme of ["light", "dark", "grayscale", "white", "black", "forest-patina", "atlas-dark"]) {
    const style = buildBasemapStyle("/tiles/planet.pmtiles", theme, origin)
    const background = style.layers.find(layer => layer.type === "background")
    assert.match(background.paint["background-color"], /^#[0-9a-f]{6}$/i, theme)
    assert.ok(style.layers.some(layer => layer.type === "symbol"), `${theme} has no label layers`)
    assert.equal(style.glyphs, `${origin}/basemap/fonts/{fontstack}/{range}.pbf`)
    assert.ok(style.sprite.startsWith(`${origin}/basemap/sprites/v4/`), style.sprite)
    assert.doesNotMatch(JSON.stringify(style), /protomaps\.github\.io/)
  }
})

test("hosted styles and the empty fallback retain their previous behavior", () => {
  const hosted = "https://tiles.example.com/style.json"
  assert.equal(buildBasemapStyle(hosted), hosted)
  assert.deepEqual(buildBasemapStyle(""), OSM_RASTER_FALLBACK)
  assert.ok(buildBasemapStyle("/tiles/planet.pmtiles", "forest-patina").sprite.endsWith("/basemap/sprites/v4/light"))
})

test("PMTiles protocol is registered once per MapLibre instance", () => {
  const calls = []
  const maplibre = { addProtocol: (...args) => calls.push(args) }
  registerPmtiles(maplibre)
  registerPmtiles(maplibre)
  assert.equal(calls.length, 1)
  assert.equal(calls[0][0], "pmtiles")
  assert.equal(typeof calls[0][1], "function")
})

test("a theme change only alters the style of PMTiles basemaps", () => {
  const hosted = "https://tiles.example.com/style.json"
  assert.equal(basemapStyleKey(hosted, "light"), basemapStyleKey(hosted, "atlas-dark"))
  assert.equal(basemapStyleKey("", "light"), basemapStyleKey(null, "atlas-dark"))
  assert.equal(basemapStyleKey("/tiles/a.pmtiles", "light"), basemapStyleKey("/tiles/a.pmtiles", "forest-patina"))
  assert.notEqual(basemapStyleKey("/tiles/a.pmtiles", "light"), basemapStyleKey("/tiles/a.pmtiles", "atlas-dark"))
  assert.notEqual(basemapStyleKey("/tiles/a.pmtiles", "light"), basemapStyleKey("/tiles/b.pmtiles", "light"))
})
