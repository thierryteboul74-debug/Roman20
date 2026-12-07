import { Controller } from "@hotwired/stimulus"

// Téléversement direct de la couverture d'un livre : soumet dès qu'un fichier est choisi.
export default class extends Controller {
  static targets = ["input", "button", "icon"]

  submit() {
    if (!this.inputTarget.files?.length) return

    this.buttonTarget.classList.add("is-uploading")
    this.iconTarget.className = "fa-solid fa-spinner fa-spin"
    this.element.requestSubmit()
  }
}
