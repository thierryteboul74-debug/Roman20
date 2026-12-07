import { Controller } from "@hotwired/stimulus"

// Roman 2.0 : texte limité à quelques lignes (classe is-clamped) avec « Afficher la suite » / « Réduire ».
// Le bouton n'apparaît que si le texte dépasse. La mesure se refait quand le texte devient visible
// (tiroir qui s'ouvre, section dépliée) : ResizeObserver.
export default class extends Controller {
  static targets = ["content", "toggle"]

  connect() {
    this.expanded = false
    this.observer = new ResizeObserver(() => this.measure())
    this.observer.observe(this.contentTarget)
  }

  disconnect() {
    this.observer?.disconnect()
  }

  measure() {
    if (this.expanded) return
    const content = this.contentTarget
    if (content.clientHeight === 0) return // pas encore visible
    const overflowing = content.scrollHeight > content.clientHeight + 2
    content.classList.toggle("is-overflowing", overflowing)
    this.toggleTarget.hidden = !overflowing
  }

  toggle() {
    this.expanded = !this.expanded
    this.contentTarget.classList.toggle("is-clamped", !this.expanded)
    this.toggleTarget.textContent = this.expanded ? "Réduire" : "Afficher la suite"
    this.toggleTarget.setAttribute("aria-expanded", this.expanded)
    if (!this.expanded) this.element.scrollIntoView({ block: "nearest" })
  }
}
