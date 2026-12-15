// Ad-cookie consent, kept in a first-party cookie so it survives across visits.
// "granted" | "denied" | null (not asked yet). Changes are announced as a window
// "kirbs:consent" event with the new value in `detail`.
const COOKIE = "kirbs_consent"
const MAX_AGE = 60 * 60 * 24 * 180

export function consent() {
  const match = document.cookie.match(/(?:^|;\s*)kirbs_consent=(granted|denied)/)
  return match ? match[1] : null
}

export function setConsent(value) {
  document.cookie = `${COOKIE}=${value}; Max-Age=${MAX_AGE}; Path=/; SameSite=Lax`
  window.dispatchEvent(new CustomEvent("kirbs:consent", {detail: value}))
}
