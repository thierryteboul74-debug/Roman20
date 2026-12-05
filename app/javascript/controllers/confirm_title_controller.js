import { Controller } from "@hotwired/stimulus"

// Suppression définitive : le bouton ne s'active que lorsque le titre exact du livre a été retapé.
// Le serveur vérifie de nouveau le titre (BooksController#destroy).
export default class extends Controller {
  static targets = ["input", "submit"]
  static values = { expected: String }

  check() {
    const typed = this.inputTarget.value.replace(/\s+/g, " ").trim()
    this.submitTarget.disabled = typed !== this.expectedValue
  }
}
