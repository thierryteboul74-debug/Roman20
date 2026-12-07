import { Controller } from "@hotwired/stimulus"

// Message discret (ex. « Ajouté à ta bibliothèque — Annuler ») qui disparaît seul après quelques secondes
export default class extends Controller {
  static values = { delay: { type: Number, default: 6000 } }

  connect() {
    this.timer = setTimeout(() => this.close(), this.delayValue)
    // Le message reste affiché tant que la souris ou le focus clavier est dessus
    this.element.addEventListener("mouseenter", this.pause)
    this.element.addEventListener("focusin", this.pause)
    this.element.addEventListener("mouseleave", this.resume)
    this.element.addEventListener("focusout", this.resume)
  }

  disconnect() {
    clearTimeout(this.timer)
  }

  pause = () => clearTimeout(this.timer)

  resume = () => {
    clearTimeout(this.timer)
    this.timer = setTimeout(() => this.close(), 2500)
  }

  close() {
    clearTimeout(this.timer)
    this.element.classList.add("is-leaving")
    setTimeout(() => this.element.remove(), 200)
  }
}
