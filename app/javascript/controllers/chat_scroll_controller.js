import { Controller } from "@hotwired/stimulus"

// Garde la zone des messages scrollée tout en bas :
// au chargement de la page, puis à chaque nouveau message ou morceau de réponse.
export default class extends Controller {
  connect() {
    this.scrollToBottom("auto")
    this.observer = new MutationObserver(() => this.scrollToBottom("smooth"))
    this.observer.observe(this.element, { childList: true, subtree: true, characterData: true })
  }

  disconnect() {
    this.observer?.disconnect()
  }

  scrollToBottom(behavior) {
    this.element.scrollTo({ top: this.element.scrollHeight, behavior: behavior })
  }
}
