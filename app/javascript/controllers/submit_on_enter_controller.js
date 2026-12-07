import { Controller } from "@hotwired/stimulus"

// Envoie le formulaire avec la touche Entrée.
// Maj + Entrée garde le comportement normal : aller à la ligne.
export default class extends Controller {
  // Quand le champ réapparaît (fin de la réponse), on remet le curseur dedans
  // Chat de l'Explorer : pas tant que le lecteur ne s'en est pas servi (la carte garde le clavier à l'ouverture)
  connect() {
    if (this.element.disabled || this.element.closest(".explorer-chat:not([data-engaged])")) return
    this.element.focus()
  }

  submit(event) {
    if (event.key !== "Enter" || event.shiftKey || event.isComposing) return

    event.preventDefault()
    if (this.element.disabled || this.element.value.trim() === "") return

    this.element.form.requestSubmit()
  }
}
