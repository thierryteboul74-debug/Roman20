import { Controller } from "@hotwired/stimulus"
// Roman 2.0 : fiche d'un personnage ou d'un lieu.
// Quand on déplie les suggestions de questions, la fiche défile pour les montrer.
export default class extends Controller {
  static targets = ["panel"]
  // Appelée par l'événement « toggle » de <details> (ouverture ou fermeture).
  reveal() {
    if (!this.element.open) return
    const reduceMotion = window.matchMedia("(prefers-reduced-motion: reduce)").matches
    requestAnimationFrame(() => {
      this.panelTarget.scrollIntoView({
        block: "nearest",
        behavior: reduceMotion ? "auto" : "smooth"
      })
    })
  }
}
