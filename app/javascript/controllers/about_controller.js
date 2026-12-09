import { Controller } from "@hotwired/stimulus"

// Roman 2.0 : présentation de l'équipe dans un ordre aléatoire
// à chaque ouverture de la fenêtre « À propos ».

export default class extends Controller {
  static targets = ["members"]

  connect() {
    this.shuffle = this.shuffle.bind(this)
    this.element.addEventListener("show.bs.modal", this.shuffle)
  }

  disconnect() {
    this.element.removeEventListener("show.bs.modal", this.shuffle)
  }

  shuffle() {
    if (!this.hasMembersTarget) return

    const members = Array.from(this.membersTarget.children)

    // Mélange aléatoire de Fisher-Yates
    for (let i = members.length - 1; i > 0; i--) {
      const j = Math.floor(Math.random() * (i + 1))

      ;[members[i], members[j]] = [members[j], members[i]]
    }

    // Réorganisation des membres dans la liste
    this.membersTarget.append(...members)
  }
}
