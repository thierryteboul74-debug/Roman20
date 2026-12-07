import { Controller } from "@hotwired/stimulus"

// Téléphone : ouvre ou ferme le tiroir de l'historique des conversations (sous-menu de la barre latérale)
export default class extends Controller {
  toggle() {
    document.documentElement.classList.toggle("history-open")
  }
}
