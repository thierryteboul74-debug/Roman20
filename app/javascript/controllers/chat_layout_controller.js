import { Controller } from "@hotwired/stimulus"

// Colonne « Mes conversations » de la page du chat :
// - sur ordinateur, le bouton la replie (mode lecture) ou la rouvre ; le choix est retenu ;
// - sur téléphone, il l'ouvre par-dessus le chat ou la referme.
export default class extends Controller {
  connect() {
    try {
      if (localStorage.getItem("roman.chatSidebarCollapsed") === "1") this.element.classList.add("is-collapsed")
    } catch (e) {}
  }

  toggle() {
    if (window.matchMedia("(max-width: 767.98px)").matches) {
      this.element.classList.toggle("is-sidebar-open")
      return
    }
    const collapsed = this.element.classList.toggle("is-collapsed")
    try {
      localStorage.setItem("roman.chatSidebarCollapsed", collapsed ? "1" : "0")
    } catch (e) {}
  }
}
