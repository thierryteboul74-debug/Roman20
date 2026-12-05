import { Controller } from "@hotwired/stimulus"

// Roman 2.0 : tiroir des sources (<dialog> natif : touche Échap et focus gérés par le navigateur).
// Il s'ouvre dès que son turbo-frame a chargé un passage ou un résumé.
export default class extends Controller {
  open() {
    if (!this.element.open) this.element.showModal()
    this.element.scrollTop = 0
    // Citation surlignée : on l'amène au milieu du tiroir
    this.element.querySelector("mark")?.scrollIntoView({ block: "center" })
  }

  close() {
    if (this.element.open) this.element.close()
  }

  // Le panneau remplit le tiroir : un clic sur <dialog> lui-même est un clic sur le fond
  closeOnBackdrop(event) {
    if (event.target === this.element) this.close()
  }

  // Réponse sans le turbo-frame attendu (session expirée, livre sans graphe) : on affiche la page reçue
  leave(event) {
    event.preventDefault()
    event.detail.visit(event.detail.response)
  }
}
