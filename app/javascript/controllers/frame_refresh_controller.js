import { Controller } from "@hotwired/stimulus"

// Roman 2.0 : recharge un turbo-frame à intervalle régulier (suivi du pipeline).
// Quand le contenu signale la fin du traitement (data-progress-finished), la page entière est
// rechargée une fois pour mettre à jour les étapes, puis le rafraîchissement s'arrête.
// Quand le contenu signale qu'il n'y a plus rien à suivre (data-refresh-stop), le rafraîchissement s'arrête.
export default class extends Controller {
  static values = { url: String, interval: { type: Number, default: 5000 } }

  connect() {
    this.onLoad = () => this.check()
    this.element.addEventListener("turbo:frame-load", this.onLoad)
    this.timer = setInterval(() => this.refresh(), this.intervalValue)
  }

  disconnect() {
    clearInterval(this.timer)
    this.element.removeEventListener("turbo:frame-load", this.onLoad)
  }

  refresh() {
    if (document.hidden) return
    if (this.element.getAttribute("src")) this.element.reload()
    else this.element.src = this.urlValue
  }

  check() {
    if (this.element.querySelector("[data-refresh-stop]")) return clearInterval(this.timer)
    if (!this.element.querySelector("[data-progress-finished]")) return
    clearInterval(this.timer)
    window.Turbo.visit(window.location.href, { action: "replace" })
  }
}
