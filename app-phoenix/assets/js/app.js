import "phoenix_html"
import {Socket} from "phoenix"
import {LiveSocket} from "phoenix_live_view"
import topbar from "../vendor/topbar"
import MapWorkspace from "./hooks/map_workspace"
import DepartureTime from "./hooks/departure_time"
import LocalTime from "./hooks/local_time"
import MapHook from "./hooks/map"
import LogStreamHook from "./hooks/log_stream"
import CopyLogsHook from "./hooks/copy_logs"
import RouteKeysHook from "./hooks/route_keys"
import SearchKeysHook from "./hooks/search_keys"
import SetupGlobe from "./hooks/setup_globe"

const csrfToken = document.querySelector("meta[name='csrf-token']").getAttribute("content")
const liveSocket = new LiveSocket("/live", Socket, {
  longPollFallbackMs: 2500,
  params: {_csrf_token: csrfToken},
  hooks: {MapWorkspace, LocalTime, DepartureTime, Map: MapHook, LogStream: LogStreamHook, CopyLogs: CopyLogsHook, SearchKeys: SearchKeysHook, RouteKeys: RouteKeysHook, SetupGlobe}
})

topbar.config({barColors: {0: "#3b82f6"}, shadowColor: "rgba(0, 0, 0, .3)"})
window.addEventListener("phx:page-loading-start", _info => topbar.show(300))
window.addEventListener("phx:page-loading-stop", _info => topbar.hide())

liveSocket.connect()
window.liveSocket = liveSocket

window.atlasToggleTheme = () => {
  const root = document.documentElement
  const current = root.getAttribute("data-theme")
  root.setAttribute(
    "data-theme",
    current === "bunker-brutalist" ? "forest-patina" : "bunker-brutalist"
  )
}
