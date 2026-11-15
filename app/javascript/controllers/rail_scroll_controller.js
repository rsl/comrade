import { Controller } from "@hotwired/stimulus"

const KEY = "comrade:rail-scroll"

// The rail outlives Turbo frame visits (the transcript column is the
// main frame; the rail never swaps), so it maintains itself here:
// after each main-frame navigation the rail-recents frame is pointed at
// the new pathname — the eager refetch brings new conversations in,
// drops archived ones, and carries the server's own `on` marking. The
// controller then puts the selection in front of the reader. On full
// loads (direct URL, hard refresh) the server's marking stands and
// connect() reveals it; with no active row (archive listings, gated
// views) the last manual scroll is restored instead.
export default class extends Controller {
  connect() {
    document.addEventListener("turbo:frame-render", this.onFrameRender)
    this.reveal()
  }

  disconnect() {
    document.removeEventListener("turbo:frame-render", this.onFrameRender)
    if (this.raf) cancelAnimationFrame(this.raf)
  }

  onFrameRender = (event) => {
    const frame = event.target
    if (frame.id === "main") {
      const rail = document.getElementById("rail-recents")
      if (rail) {
        // A srcless frame ignores reload(); point src at the new pathname
        // to trigger the first refetch. Once src'd, a changed pathname
        // refetches via the src set, and a same-path visit (unarchive
        // redirect lands where it started) needs an explicit reload —
        // the rail's data changed without the address moving.
        if (rail.getAttribute("src") === location.pathname) {
          rail.reload()
        } else {
          rail.src = location.pathname
        }
      }
      this.remark()
    } else if (frame.id === "rail-recents") {
      this.reveal()
    }
  }

  remark() {
    this.element.querySelectorAll("a.c-idx").forEach((link) => {
      link.classList.toggle("on", new URL(link.href).pathname === location.pathname)
    })
  }

  reveal() {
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
}
