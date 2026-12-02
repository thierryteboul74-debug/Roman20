import { Controller } from "@hotwired/stimulus"

// Envoie le formulaire avec la touche Entrée.
// Maj + Entrée garde le comportement normal : aller à la ligne.
export default class extends Controller {
  submit(event) {
    if (event.key !== "Enter" || event.shiftKey || event.isComposing) return

    event.preventDefault()
    if (this.element.value.trim() === "") return

    this.element.form.requestSubmit()
  }
}
