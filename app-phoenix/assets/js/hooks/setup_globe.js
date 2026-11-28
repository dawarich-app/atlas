// Display-only globe for the setup wizard: land plus the outlines of the
// chosen regions. The LiveView pushes "globe:regions" with outline keys; the
// globe turns to face them, always whole and at the same size. Dragging
// rotates; nothing is selectable.
import {geoOrthographic, geoPath, geoCentroid, geoInterpolate, geoGraticule10} from "../../vendor/d3-geo"

const EUROPE = [15, 50]
const DURATION = 700
const graticule = geoGraticule10()
let data // shared by every mount: {land, outlines: Map}

function load() {
  const json = path => fetch(path).then(r => (r.ok ? r.json() : null)).catch(() => null)
  data ||= Promise.all([json("/regions/land.json"), json("/regions/outlines.json")]).then(([land, outlines]) => ({
    land,
    outlines: new Map((outlines?.features || []).map(f => [f.properties.name, f]))
  }))
  return data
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
    if (this.canvas.width !== w * ratio || this.canvas.height !== h * ratio) {
      this.canvas.width = w * ratio
      this.canvas.height = h * ratio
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
    ctx.save()
    if (land) {
      ctx.beginPath()
      path(land)
      ctx.clip("evenodd")
    }
    for (const feature of this.features) {
      fill(feature, primary, 0.7)
      stroke(feature, primary, 1)
    }
    ctx.restore()
    stroke({type: "Sphere"}, base, 1)
  }
}
