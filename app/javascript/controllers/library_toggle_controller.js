import { Controller } from "@hotwired/stimulus"

// Bouton « Dans ma bibliothèque » : juste après l'ajout, le survol n'affiche pas encore « Retirer »
// (la souris est encore dessus) ; il redevient normal dès qu'elle quitte le bouton.
export default class extends Controller {
  settle(event) {
    event.currentTarget.classList.remove("is-fresh")
  }
}
