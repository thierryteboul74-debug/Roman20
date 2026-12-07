import { Controller } from "@hotwired/stimulus"

// Écran Explorer (graphs/show) : la frise en tête sur toute la largeur, puis trois colonnes
// (zone d'information, chat, carte de l'univers).
//  - la frise s'escamote vers le haut : il n'en reste que sa ligne de titre et ses commandes ;
//  - la carte peut être masquée entièrement (bouton de la frise, ou croix posée sur la carte) ; elle réapparaît
//    d'un clic sur le bouton de la frise, ou d'elle-même quand le lecteur demande à voir quelque chose sur la carte ;
//  - plein écran d'une zone : elle occupe tout l'écran à côté de la barre latérale ; Échap ou le même bouton revient.
// Les deux choix sont retenus dans le navigateur. L'état est porté par des classes (is-story-collapsed,
// is-map-hidden, has-max / is-max).
const MAP_KEY = "roman.explorerMap"     // "hidden" ou ""
const STORY_KEY = "roman.explorerStory" // "collapsed" ou ""

export default class extends Controller {
  connect() {
    this.setMapHidden(this.stored(MAP_KEY) === "hidden")
    this.setStoryCollapsed(this.stored(STORY_KEY) === "collapsed")
    this.onKey = (event) => { if (event.key === "Escape" && this.maximized && !document.querySelector("dialog[open]")) this.restore() }
    document.addEventListener("keydown", this.onKey)
  }

  disconnect() {
    document.removeEventListener("keydown", this.onKey)
    clearTimeout(this.settle)
  }

  toggleMap() {
    if (!this.mapHidden && this.element.querySelector(".explorer__map.is-max")) this.restore()
    this.setMapHidden(!this.mapHidden)
    this.store(MAP_KEY, this.mapHidden ? "hidden" : "")
  }

  // Le lecteur demande à voir quelque chose sur la carte (exploration, entité révélée) : elle réapparaît
  expandMap() {
    if (!this.mapHidden) return
    this.setMapHidden(false)
    this.store(MAP_KEY, "")
  }

  setMapHidden(hidden) {
    this.element.classList.toggle("is-map-hidden", hidden)
    const toggle = this.element.querySelector(".explorer__map-toggle")
    if (toggle) {
      const label = hidden ? "Afficher la carte de l'univers" : "Masquer la carte de l'univers"
      toggle.setAttribute("aria-pressed", String(!hidden))
      toggle.setAttribute("aria-label", label)
      toggle.title = label
    }
    this.relayout()
  }

  get mapHidden() {
    return this.element.classList.contains("is-map-hidden")
  }

  toggleStory() {
    const collapsed = !this.element.classList.contains("is-story-collapsed")
    this.setStoryCollapsed(collapsed)
    this.store(STORY_KEY, collapsed ? "collapsed" : "")
  }

  setStoryCollapsed(collapsed) {
    this.element.classList.toggle("is-story-collapsed", collapsed)
    const toggle = this.element.querySelector(".explorer__story-toggle")
    if (toggle) {
      const label = collapsed ? "Déployer la frise" : "Escamoter la frise"
      toggle.setAttribute("aria-expanded", String(!collapsed))
      toggle.setAttribute("aria-label", label)
      toggle.title = label
      toggle.querySelector("i")?.classList.replace(collapsed ? "fa-chevron-up" : "fa-chevron-down",
                                                   collapsed ? "fa-chevron-down" : "fa-chevron-up")
    }
    this.relayout()
  }

  stored(key) {
    try { return localStorage.getItem(key) || "" } catch (_) { return "" } // stockage indisponible
  }

  store(key, value) {
    try { localStorage.setItem(key, value) } catch (_) { /* stockage indisponible */ }
  }

  // Le chat reprend ou démarre une conversation : une autre zone en plein écran le masquerait
  expandChat() {
    if (this.maximized && !this.element.querySelector(".explorer__chat.is-max")) this.restore()
  }

  // Un élément est choisi sur la carte : sa fiche doit être visible
  showSheet() {
    if (this.maximized && !this.element.querySelector(".explorer__sheet.is-max")) this.restore()
  }

  // La carte, la frise et le compagnon de lecture (companion_controller.js) se recalent après le changement de disposition
  relayout() {
    requestAnimationFrame(() => window.dispatchEvent(new Event("resize")))
    clearTimeout(this.settle)
    this.settle = setTimeout(() => window.dispatchEvent(new Event("resize")), 400) // après le changement de disposition
  }

  maximize({ currentTarget }) {
    const zone = currentTarget.closest(".explorer__zone")
    if (zone.classList.contains("is-max")) return this.restore()
    this.restore()
    zone.classList.add("is-max")
    this.element.classList.add("has-max")
    window.scrollTo({ top: 0 })
    this.relayout()
  }

  restore() {
    if (!this.maximized) return
    this.element.classList.remove("has-max")
    this.element.querySelectorAll(".explorer__zone.is-max").forEach((zone) => zone.classList.remove("is-max"))
    this.relayout()
  }

  get maximized() {
    return this.element.classList.contains("has-max")
  }
}
