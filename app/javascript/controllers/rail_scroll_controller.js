import { Controller } from "@hotwired/stimulus"

const KEY = "comrade:rail-scroll"

// The rail's list survives Turbo visits only as a fresh render — the
// body swap resets its scroll, so the active row lands below the fold
// exactly when the reader just chose it. This puts the selection back
// in front of the reader: the `on` row scrolls into view on every
// connect; without one (archive listings, gated views) the last manual
// scroll is restored instead.
export default class extends Controller {
  connect() {
    const on = this.element.querySelector(".on")
    if (on) {
      on.scrollIntoView({ block: "nearest" })
    } else {
      const saved = sessionStorage.getItem(KEY)
      if (saved) this.element.scrollTop = Number(saved)
    }
  }

  scroll() {
    if (this.raf) return
    this.raf = requestAnimationFrame(() => {
      this.raf = null
      sessionStorage.setItem(KEY, String(this.element.scrollTop))
    })
  }

  disconnect() {
    if (this.raf) cancelAnimationFrame(this.raf)
  }
}
