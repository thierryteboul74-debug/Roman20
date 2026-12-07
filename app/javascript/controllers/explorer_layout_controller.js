import { Controller } from "@hotwired/stimulus"

// Écran Explorer (graphs/show) : disposition des quatre zones.
//  - le chat grandit tout seul avec la conversation, jusqu'à ne laisser à la zone d'information que la hauteur de
//    la frise (--chat-rows) ; la conversation reste ainsi visible sans défiler tant que c'est possible ;
//  - triangle du chat : ▲ déplie (le chat monte et prend la place de la zone d'information, réduite à la hauteur
//    de la frise) ; ▼ replie, dès que le chat est déplié, par le lecteur ou tout seul. Replié, il ne grandit plus
//    tout seul jusqu'à ce que le lecteur le déplie de nouveau (choix retenu dans le navigateur) ;
//  - plein écran d'une zone : elle occupe tout l'écran à côté de la barre latérale ; Échap ou le même bouton revient.
// L'état est porté par des classes (is-chat-tall, is-chat-grown, is-chat-collapsed, has-max / is-max) : les boutons
// rendus de nouveau (chat rechargé) montrent la bonne icône sans rien synchroniser.
const CHAT_KEY = "roman.explorerChat" // "tall" (déplié), "collapsed" (replié) ou "" (suit la conversation)
const TIMELINE_KEY = "roman.explorerTimeline" // "vertical" ou "horizontal"

export default class extends Controller {
  connect() {
    this.chat = this.element.querySelector(".explorer__chat")
    this.fitSoon = this.fitSoon.bind(this)
    this.observer = new MutationObserver(this.fitSoon) // messages ajoutés, réponse en cours d'écriture, cadre rechargé
    this.observer.observe(this.chat, { childList: true, subtree: true, characterData: true })
    window.addEventListener("resize", this.fitSoon)
    this.fitSoon()
    try { this.setChatMode(localStorage.getItem(CHAT_KEY) || "") } catch (_) { /* stockage indisponible */ }
    try { this.setTimelineMode(localStorage.getItem(TIMELINE_KEY) || "horizontal") } catch (_) { /* stockage indisponible */ }
    this.onKey = (event) => { if (event.key === "Escape" && this.maximized && !document.querySelector("dialog[open]")) this.restore() }
    document.addEventListener("keydown", this.onKey)
  }

  disconnect() {
    document.removeEventListener("keydown", this.onKey)
    window.removeEventListener("resize", this.fitSoon)
    this.observer.disconnect()
    cancelAnimationFrame(this.frame)
  }

  fitSoon() {
    cancelAnimationFrame(this.frame)
    this.frame = requestAnimationFrame(() => this.fitChat())
  }

  // Hauteur voulue = en-tête et saisie du chat + toute la conversation ; au moins la part habituelle (1 / 2,1 de la
  // colonne), au plus toute la colonne sous la frise. Ordinateur seulement (ailleurs, les zones s'empilent).
  fitChat() {
    const scroller = this.chat.querySelector(".explorer-chat__messages")
    const thread = scroller?.firstElementChild
    if (!thread || this.maximized || this.chatMode === "collapsed" || !window.matchMedia("(min-width: 992px)").matches) {
      return this.setChatRows(null)
    }
    const styles = getComputedStyle(this.element)
    const gap = parseFloat(styles.rowGap) || 0
    const inner = this.element.clientHeight - parseFloat(styles.paddingTop) - parseFloat(styles.paddingBottom)
    const below = inner - this.element.querySelector(".explorer__story").offsetHeight - gap // lignes 2 et 3
    const usual = (below - gap) / 2.1
    const padding = parseFloat(getComputedStyle(scroller).paddingTop) + parseFloat(getComputedStyle(scroller).paddingBottom)
    const wanted = this.chat.offsetHeight - scroller.clientHeight + thread.scrollHeight + padding
    this.setChatRows(wanted > usual + 1 ? Math.round(Math.min(wanted, below - gap)) : null)
  }

  setChatRows(height) {
    const value = height === null ? "" : `${height}px`
    this.element.classList.toggle("is-chat-grown", height !== null)
    if (this.element.style.getPropertyValue("--chat-rows") === value) return
    if (value) this.element.style.setProperty("--chat-rows", value)
    else this.element.style.removeProperty("--chat-rows")
    this.relayout()
  }

  // ▲ / ▼ : déplié (par le lecteur, ou tout seul avec la conversation) -> replié ; sinon -> déplié
  toggleTall() {
    const unfolded = this.chatMode === "tall" || this.element.classList.contains("is-chat-grown")
    this.setChatMode(unfolded ? "collapsed" : "tall")
    try { localStorage.setItem(CHAT_KEY, this.chatMode) } catch (_) { /* stockage indisponible */ }
    this.fitSoon()
    this.relayout()
  }

  expandChat() {
    if (this.maximized && !this.chat.classList.contains("is-max")) this.restore()
    this.setChatMode("tall")
    try { localStorage.setItem(CHAT_KEY, this.chatMode) } catch (_) { /* stockage indisponible */ }
    this.fitSoon()
    this.relayout()
  }

  setChatMode(mode) {
    this.chatMode = mode
    this.element.classList.toggle("is-chat-tall", mode === "tall")
    this.element.classList.toggle("is-chat-collapsed", mode === "collapsed")
  }

  // Le compagnon de lecture (companion_controller.js) se recale sur l'en-tête du chat déplacé
  relayout() {
    requestAnimationFrame(() => window.dispatchEvent(new Event("resize")))
    clearTimeout(this.settle)
    this.settle = setTimeout(() => window.dispatchEvent(new Event("resize")), 400) // après la transition des lignes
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

  showSheet() {
    if (this.maximized && !this.element.querySelector(".explorer__sheet.is-max")) this.restore()
    this.setChatMode("collapsed")
    try { localStorage.setItem(CHAT_KEY, this.chatMode) } catch (_) { /* stockage indisponible */ }
    this.fitSoon()
    this.relayout()
  }

  chatSubmit({ target }) {
    if (!target.closest(".explorer__chat")) return
    if (target.matches("form[data-explorer-new-chat]")) return this.expandChat()
    const zone = this.element.querySelector(".explorer__chat")
    if (zone && !zone.classList.contains("is-max")) this.maximize({ currentTarget: zone.querySelector(".explorer__max") })
  }

  toggleTimeline() {
    this.setTimelineMode(this.timelineMode === "vertical" ? "horizontal" : "vertical")
    try { localStorage.setItem(TIMELINE_KEY, this.timelineMode) } catch (_) { /* stockage indisponible */ }
    this.relayout()
  }

  setTimelineMode(mode) {
    this.timelineMode = mode
    this.element.classList.toggle("is-timeline-vertical", mode === "vertical")
    const button = this.element.querySelector(".book-strip__orientation")
    if (!button) return
    const vertical = mode === "vertical"
    button.setAttribute("aria-pressed", String(vertical))
    button.setAttribute("aria-label", `Afficher la frise ${vertical ? "horizontalement" : "verticalement"}`)
    button.title = `Afficher la frise ${vertical ? "horizontalement" : "verticalement"}`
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
