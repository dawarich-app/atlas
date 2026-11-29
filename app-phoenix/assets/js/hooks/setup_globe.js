// Display-only globe for the setup wizard: land plus the outlines of the
// chosen regions. The LiveView pushes "globe:regions" with outline keys; the
// globe turns to face them, always whole and at the same size. Dragging
// rotates; nothing is selectable.
import {geoOrthographic, geoPath, geoCentroid, geoContains, geoInterpolate, geoGraticule10} from "../../vendor/d3-geo"

const EUROPE = [15, 50]
const DURATION = 700
const graticule = geoGraticule10()
let data // shared by every mount: {land, outlines: Map}

function load() {
  const json = path => fetch(path).then(r => (r.ok ? r.json() : null)).catch(() => null)
  data ||= Promise.all([json("/regions/land.json"), json("/regions/outlines.json")]).then(([land, outlines]) => {
    // A failed fetch is retried by the next mount instead of sticking for the session.
    if (!land || !outlines) data = undefined
    return {
      land,
      landPoints: (land?.features || []).flatMap(f => f.geometry.coordinates.flatMap(polygon => polygon[0])),
      outlines: new Map((outlines?.features || []).map(f => [f.properties.name, f]))
    }
  })
  return data
}

// No coastline vertex inside the outline: the land data has nothing to clip it to.
// (A centroid test fails for coastal regions whose centroid lies at sea.)
export function isIsland(feature, landPoints) {
  const coords = feature.geometry.coordinates.flat(2)
  const xs = coords.map(c => c[0])
  const ys = coords.map(c => c[1])
  const [w, e, s, n] = [Math.min(...xs), Math.max(...xs), Math.min(...ys), Math.max(...ys)]
  const near = e - w > 180 ? landPoints : landPoints.filter(([x, y]) => x >= w && x <= e && y >= s && y <= n)
  return !near.some(p => geoContains(feature, p))
}

export default {
  mounted() {
    this.canvas = this.el.querySelector("canvas")
    this.center = EUROPE
    this.features = []
    this.planet = false
    this.keys = []
    this.reduced = window.matchMedia("(prefers-reduced-motion: reduce)")
    this.resizer = new ResizeObserver(() => this.draw())
    this.resizer.observe(this.el)
    this.handleEvent("globe:regions", ({keys, planet}) => {
      this.keys = keys
      this.planet = planet
      this.focus()
    })
    this.bindDrag()
    load().then(loaded => {
      this.data = loaded
      this.focus()
    })
  },

  destroyed() {
    this.resizer.disconnect()
    cancelAnimationFrame(this.frame)
  },

  focus() {
    if (!this.data) return
    this.features = this.keys.map(k => this.data.outlines.get(k)).filter(Boolean)
    // Islands too small for the 1:110m land (Malta, Faroe) would vanish when
    // clipped to the coastline; decide once per selection, not per frame.
    this.islands = new Set(this.features.filter(f => isIsland(f, this.data.landPoints)))
    const facing = this.features.length && !this.planet
      ? geoCentroid({type: "FeatureCollection", features: this.features})
      : this.center
    this.turnTo(facing)
  },

  turnTo(center) {
    cancelAnimationFrame(this.frame)
    if (this.reduced.matches) {
      this.center = center
      return this.draw()
    }
    const path = geoInterpolate(this.center, center)
    const start = performance.now()
    const step = now => {
      const t = Math.min(1, (now - start) / DURATION)
      this.center = path(t === 1 ? 1 : 1 - Math.pow(2, -10 * t))
      this.draw()
      if (t < 1) this.frame = requestAnimationFrame(step)
    }
    this.frame = requestAnimationFrame(step)
  },

  bindDrag() {
    let last = null
    this.canvas.addEventListener("pointerdown", e => {
      cancelAnimationFrame(this.frame)
      last = [e.clientX, e.clientY]
      this.canvas.setPointerCapture(e.pointerId)
    })
    this.canvas.addEventListener("pointermove", e => {
      if (!last) return
      const [lon, lat] = this.center
      this.center = [lon - (e.clientX - last[0]) * 0.35, Math.max(-85, Math.min(85, lat + (e.clientY - last[1]) * 0.35))]
      last = [e.clientX, e.clientY]
      this.draw()
    })
    const stop = () => { last = null }
    this.canvas.addEventListener("pointerup", stop)
    this.canvas.addEventListener("pointercancel", stop)
  },

  draw() {
    const ratio = window.devicePixelRatio || 1
    const {clientWidth: w, clientHeight: h} = this.el
    if (!w || !h) return
    // Canvas sizes are integers; compare rounded values or a fractional ratio
    // reallocates the backing store on every frame.
    const [cw, ch] = [Math.round(w * ratio), Math.round(h * ratio)]
    if (this.canvas.width !== cw || this.canvas.height !== ch) {
      this.canvas.width = cw
      this.canvas.height = ch
    }
    const css = getComputedStyle(this.el)
    const color = name => css.getPropertyValue(name).trim()
    const ctx = this.canvas.getContext("2d")
    ctx.setTransform(ratio, 0, 0, ratio, 0, 0)
    ctx.clearRect(0, 0, w, h)

    const projection = geoOrthographic()
      .translate([w / 2, h / 2])
      .scale((Math.min(w, h) / 2) * 0.94)
      .rotate([-this.center[0], -this.center[1]])
      .precision(0.3)
    const path = geoPath(projection, ctx)
    const fill = (shape, style, alpha = 1) => {
      ctx.beginPath()
      path(shape)
      ctx.globalAlpha = alpha
      ctx.fillStyle = style
      ctx.fill()
      ctx.globalAlpha = 1
    }
    const stroke = (shape, style, width, alpha = 1) => {
      ctx.beginPath()
      path(shape)
      ctx.globalAlpha = alpha
      ctx.strokeStyle = style
      ctx.lineWidth = width
      ctx.stroke()
      ctx.globalAlpha = 1
    }

    const base = color("--color-base-300")
    const primary = color("--color-primary")
    const land = this.data?.land
    fill({type: "Sphere"}, color("--color-base-100"))
    stroke(graticule, base, 0.5, 0.45)
    if (land) fill(land, base)
    if (this.planet && land) fill(land, primary, 0.7)

    // Extracts reach a few km out to sea; clip them to the coastline.
    const islands = this.islands || new Set()
    const coastal = this.features.filter(f => !islands.has(f))
    ctx.save()
    if (land) {
      ctx.beginPath()
      path(land)
      ctx.clip("evenodd")
    }
    for (const feature of coastal) {
      fill(feature, primary, 0.7)
      stroke(feature, primary, 1)
    }
    ctx.restore()
    for (const feature of islands) {
      fill(feature, primary, 0.7)
      stroke(feature, primary, 1)
    }
    stroke({type: "Sphere"}, base, 1)
  }
}
