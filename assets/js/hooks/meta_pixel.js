import {consent} from "../consent"

// Meta (Facebook) pixel integration. Inert unless a layout renders
//   <div id="meta-pixel" phx-hook="MetaPixel" data-pixel-id={@meta_pixel_id}></div>
// (only when @meta_pixel_id is set), and the pixel only loads once the visitor has accepted
// ad cookies in the cookie banner (see consent.js). The server fires events through
// KirbsWeb.Track, which does push_event(socket, "meta_pixel", %{event: "Purchase", ...});
// without consent they are dropped.
function loadPixel(pixelId) {
  if (window.fbq) return window.fbq("consent", "grant")
  const fbq = (window.fbq = function () {
    fbq.callMethod ? fbq.callMethod.apply(fbq, arguments) : fbq.queue.push(arguments)
  })
  if (!window._fbq) window._fbq = fbq
  fbq.push = fbq
  fbq.loaded = true
  fbq.version = "2.0"
  fbq.queue = []
  const s = document.createElement("script")
  s.async = true
  s.src = "https://connect.facebook.net/en_US/fbevents.js"
  document.head.appendChild(s)
  window.fbq("init", pixelId)
}

function seen(key) {
  try { return localStorage.getItem(key) !== null } catch (_) { return false }
}

function remember(key) {
  try { localStorage.setItem(key, "1") } catch (_) {}
}

export const MetaPixel = {
  mounted() {
    this.pixelId = this.el.dataset.pixelId
    if (!this.pixelId) return

    this.onConsent = ({detail}) => {
      if (detail === "granted") this.start()
      else if (window.fbq) window.fbq("consent", "revoke")
    }
    window.addEventListener("kirbs:consent", this.onConsent)
    if (consent() === "granted") this.start()

    this.handleEvent("meta_pixel", ({event, data, event_id}) => {
      if (consent() !== "granted") return
      if (!event_id) return window.fbq("track", event, data || {})
      // One send per event id per browser, so reloading the order page doesn't repeat Purchase.
      const key = `meta_pixel:${event}:${event_id}`
      if (seen(key)) return
      window.fbq("track", event, data || {}, {eventID: event_id})
      remember(key)
    })
  },

  start() {
    loadPixel(this.pixelId)
    window.fbq("track", "PageView")
  },

  destroyed() {
    if (this.onConsent) window.removeEventListener("kirbs:consent", this.onConsent)
  },
}
