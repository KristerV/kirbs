import {consent, setConsent} from "../consent"

// The cookie banner (KirbsWeb.Layouts.cookie_banner). Shows itself until the visitor picks
// one of the buttons ([data-consent=granted|denied]); reopened by a "kirbs:open-consent"
// event dispatched on it (the footer's "Küpsiste seaded").
export const CookieConsent = {
  mounted() {
    this.el.addEventListener("click", e => {
      const button = e.target.closest("[data-consent]")
      if (!button) return
      setConsent(button.dataset.consent)
      this.hide()
    })
    this.el.addEventListener("kirbs:open-consent", () => this.show())
    if (!consent()) this.show()
  },

  show() {
    this.el.classList.remove("hidden")
    requestAnimationFrame(() => this.el.classList.remove("translate-y-6", "opacity-0"))
  },

  hide() {
    this.el.classList.add("translate-y-6", "opacity-0")
    setTimeout(() => this.el.classList.add("hidden"), 200)
  },
}
