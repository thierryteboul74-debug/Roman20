import { Controller } from "@hotwired/stimulus"

// Suggestions du chat de l'Explorer (chats/_panel) : toujours dépliées, en une rangée qu'on fait glisser.
// Le volet « ampoule » du Chat (chats/_suggestions) se referme tout seul ; ici on le garde ouvert, y compris quand
// ChatResponseJob remplace #suggestions après une réponse (le conteneur de ce contrôleur, lui, n'est pas remplacé).
export default class extends Controller {
  connect() {
    this.keepOpen = () => this.element.querySelectorAll("details.chat-suggest__box").forEach((box) => {
      if (!box.open) box.open = true
    })
    this.observer = new MutationObserver(this.keepOpen)
    this.observer.observe(this.element, { childList: true, subtree: true, attributes: true, attributeFilter: ["open"] })
    this.keepOpen()
  }

  disconnect() {
    this.observer?.disconnect()
  }
}
