// Meta (Facebook) pixel integration. Inert unless a layout renders
//   <div id="meta-pixel" phx-hook="MetaPixel" data-pixel-id={@meta_pixel_id}></div>
// (only when @meta_pixel_id is set). The server fires events through KirbsWeb.Track, which
// does push_event(socket, "meta_pixel", %{event: "Purchase", data: %{...}}).
function loadPixel(pixelId) {
  if (window.fbq) return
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
    const pixelId = this.el.dataset.pixelId
    if (!pixelId) return
    loadPixel(pixelId)
    window.fbq("track", "PageView")
    this.handleEvent("meta_pixel", ({event, data, event_id}) => {
      if (!event_id) return window.fbq("track", event, data || {})
      // One send per event id per browser, so reloading the order page doesn't repeat Purchase.
      const key = `meta_pixel:${event}:${event_id}`
      if (seen(key)) return
      window.fbq("track", event, data || {}, {eventID: event_id})
      remember(key)
    })
  },
}
