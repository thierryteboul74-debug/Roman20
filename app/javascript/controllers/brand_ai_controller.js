import { Controller } from "@hotwired/stimulus"

// Clin d'œil IA sur le titre de la navigation (shared/_navbar) : ROMAN → ROMAIN.
// Le A s'allume en violet et un I violet se trace sur la barre gauche du N, quelques secondes, puis tout
// redevient normal. Quand : à chaque arrivée sur une page (la navigation est redessinée à chaque page),
// et à chaque survol du nom (souris ou clavier).
const START_DELAY = 500
const DURATION = 3000

export default class extends Controller {
  static targets = ["word"]

  connect() {
    // Aperçu Turbo (page en cache affichée un instant) : on attend la vraie page
    if (document.documentElement.hasAttribute("data-turbo-preview")) return
    this.startTimer = setTimeout(() => this.play(), START_DELAY)
  }

  disconnect() {
    clearTimeout(this.startTimer)
    clearTimeout(this.endTimer)
  }

  play() {
    if (!this.hasWordTarget || this.wordTarget.classList.contains("is-ai")) return
    this.wordTarget.classList.add("is-ai")
    this.endTimer = setTimeout(() => this.wordTarget.classList.remove("is-ai"), DURATION)
  }
}
