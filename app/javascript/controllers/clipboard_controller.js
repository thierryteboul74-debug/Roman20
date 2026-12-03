import { Controller } from "@hotwired/stimulus"

// Bouton « Copier » sous une réponse : copie le texte et affiche « Copié » un instant
export default class extends Controller {
  static values = { content: String }
  static targets = ["label"]

  async copy() {
    try {
      await navigator.clipboard.writeText(this.contentValue)
      this.labelTarget.textContent = "Copié"
      setTimeout(() => { this.labelTarget.textContent = "Copier" }, 1500)
    } catch (e) {
      this.labelTarget.textContent = "Copie impossible"
    }
  }
}
