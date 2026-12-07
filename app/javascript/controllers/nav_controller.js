import { Controller } from "@hotwired/stimulus"

// Barre latérale (connecté) :
// - ordinateur : repliée en mini-barre d'icônes ou dépliée ; le choix est retenu dans le navigateur.
//   La classe est posée sur <html> dès le chargement (layouts/application) pour éviter un saut d'affichage.
// - ordinateur, colonne dépliée : largeur réglable en glissant son bord droit (ou aux flèches du clavier),
//   retenue dans le navigateur (variable CSS --sidebar-width, posée sur <html> dès le chargement) ;
// - téléphone : l'historique des conversations s'ouvre en tiroir (bouton de l'en-tête du chat).
const KEY = "roman.navCollapsed"
const WIDTH_KEY = "roman.navWidth"
const MIN_WIDTH = 200
const MAX_WIDTH = 480
const DEFAULT_WIDTH = 240

export default class extends Controller {
  static targets = ["resize"]

  connect() {
    document.documentElement.classList.remove("history-open") // nouvelle page : tiroir fermé
    this.updateLabel()
  }

  toggle() {
    const collapsed = document.documentElement.classList.toggle("nav-collapsed")
    try { localStorage.setItem(KEY, collapsed ? "1" : "0") } catch (_) { /* stockage indisponible */ }
    this.updateLabel()
  }

  // ---------- Largeur de la colonne

  startResize(event) {
    if (event.button !== 0) return
    event.preventDefault()
    const handle = event.currentTarget
    handle.setPointerCapture(event.pointerId)
    handle.classList.add("is-dragging")
    document.body.style.cursor = "col-resize"
    document.body.style.userSelect = "none"
    const left = this.element.getBoundingClientRect().left
    const move = (e) => this.setWidth(e.clientX - left, false)
    const stop = () => {
      handle.classList.remove("is-dragging")
      document.body.style.cursor = ""
      document.body.style.userSelect = ""
      handle.removeEventListener("pointermove", move)
      handle.removeEventListener("pointerup", stop)
      handle.removeEventListener("pointercancel", stop)
      this.saveWidth()
    }
    handle.addEventListener("pointermove", move)
    handle.addEventListener("pointerup", stop)
    handle.addEventListener("pointercancel", stop)
  }

  resizeKey(event) {
    const step = { ArrowLeft: -16, ArrowRight: 16 }[event.key]
    if (!step) return
    event.preventDefault()
    this.setWidth(this.width + step)
  }

  resetWidth() {
    this.setWidth(DEFAULT_WIDTH)
  }

  get width() {
    return this.element.getBoundingClientRect().width
  }

  setWidth(px, save = true) {
    const width = Math.round(Math.min(MAX_WIDTH, Math.max(MIN_WIDTH, px)))
    document.documentElement.style.setProperty("--sidebar-width", `${width}px`)
    this.resizeTarget.setAttribute("aria-valuenow", width)
    window.dispatchEvent(new Event("resize")) // la carte et le compagnon se recalent
    if (save) this.saveWidth()
  }

  saveWidth() {
    try { localStorage.setItem(WIDTH_KEY, String(Math.round(this.width))) } catch (_) { /* stockage indisponible */ }
  }

  closeHistory() {
    document.documentElement.classList.remove("history-open")
  }

  updateLabel() {
    const button = this.element.querySelector(".app-navbar__collapse")
    if (!button) return
    const collapsed = document.documentElement.classList.contains("nav-collapsed")
    button.setAttribute("aria-label", collapsed ? "Déplier la barre latérale" : "Replier la barre latérale")
    button.setAttribute("aria-expanded", collapsed ? "false" : "true")
  }
}
