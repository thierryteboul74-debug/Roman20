import { Controller } from "@hotwired/stimulus"

// Roman 2.0 : gestion des suggestions dans la barre d'écriture.
export default class extends Controller {
  connect() {
    this.handleOutsideClick = this.closeOutside.bind(this)
    this.handleKeydown = this.closeOnEscape.bind(this)

    document.addEventListener("click", this.handleOutsideClick)
    document.addEventListener("keydown", this.handleKeydown)
  }

  disconnect() {
    document.removeEventListener("click", this.handleOutsideClick)
    document.removeEventListener("keydown", this.handleKeydown)
  }

  // Insère la question sélectionnée sans envoyer le message. Dans le chat de l'Explorer, la question part aussitôt.
  select(event) {
    event.preventDefault()

    const question = event.params.question
    const input = this.element.querySelector(
      '#message_form textarea[name="message[content]"]'
    )

    if (!input || input.disabled || typeof question !== "string") return

    input.value = question

    input.dispatchEvent(
      new Event("input", { bubbles: true })
    )

    input.dispatchEvent(
      new Event("change", { bubbles: true })
    )

    this.close()

    // Chat de l'Explorer : un clic sur une suggestion l'envoie directement, sans la laisser dans le champ
    if (this.element.matches(".explorer-chat__composer")) {
      input.form.requestSubmit()
      return
    }

    input.focus({ preventScroll: true })
    input.setSelectionRange(input.value.length, input.value.length)
  }

  // Referme le volet.
  close() {
    const details = this.element.querySelector(".chat-suggest__box")

    if (details) {
      details.open = false
    }
  }

  // Referme le volet lors d'un clic à l'extérieur.
  closeOutside(event) {
    const details = this.element.querySelector(".chat-suggest__box")

    if (details?.open && !details.contains(event.target)) {
      this.close()
    }
  }

  // Referme le volet avec la touche Échap.
  closeOnEscape(event) {
    if (event.key !== "Escape") return

    const details = this.element.querySelector(".chat-suggest__box")

    if (details?.open) {
      this.close()
      details.querySelector("summary")?.focus({ preventScroll: true })
    }
  }
}
