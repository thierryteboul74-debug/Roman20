import { Controller } from "@hotwired/stimulus"

// Gère le défilement de la zone des messages sans gêner la lecture :
// - à l'ouverture, on se place au début du dernier échange (la dernière question) ;
// - quand l'utilisateur envoie une question, on l'amène en haut de la zone,
//   et la réponse s'écrit en dessous SANS faire défiler la page.
// L'utilisateur lit donc la réponse depuis son début, à son rythme.
export default class extends Controller {
  connect() {
    const lastQuestion = this.lastUserMessage()
    if (lastQuestion) this.scrollTo(lastQuestion, "auto")

    // On ne surveille que les messages ajoutés directement dans la zone (pas chaque mot de la réponse)
    this.observer = new MutationObserver((mutations) => {
      mutations.forEach((mutation) => {
        mutation.addedNodes.forEach((node) => {
          if (node.nodeType === Node.ELEMENT_NODE && node.classList.contains("message--user")) {
            this.scrollTo(node, "smooth")
          }
        })
      })
    })
    // subtree : les messages sont ajoutés dans le fil (#messages), à l'intérieur de la zone qui défile
    this.observer.observe(this.element, { childList: true, subtree: true })
  }

  disconnect() {
    this.observer?.disconnect()
  }

  lastUserMessage() {
    const questions = this.element.querySelectorAll(".message--user")
    return questions[questions.length - 1]
  }

  // Fait défiler la zone pour que l'élément apparaisse en haut
  scrollTo(element, behavior) {
    const top = element.getBoundingClientRect().top - this.element.getBoundingClientRect().top + this.element.scrollTop - 8
    this.element.scrollTo({ top: top, behavior: behavior })
  }
}
