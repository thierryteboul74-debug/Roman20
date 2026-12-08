import { Controller } from "@hotwired/stimulus"

// Roman 2.0 : fenêtre « Résumé de l'histoire » de l'Explorer (graphs/show). Le contenu vient de stories/show, dans la
// turbo-frame « story_sheet » que la frise tient déjà à jour (graph_controller.js#showStory).
//  - « Résumé de l'histoire » (open) ouvre la fenêtre ; croix, Échap ou clic à côté (close) la ferment ;
//  - la liste des chapitres et les boutons Précédent / Suivant changent le résumé affiché, sans toucher à la carte ;
//  - « Voir sur la carte » choisit ce chapitre sur la frise (story-modal:map) et referme la fenêtre.
// Le marque-page actif est transmis à chaque demande : le résumé ne dépasse jamais le dernier chapitre lu.
export default class extends Controller {
  static targets = ["dialog", "frame"]
  static values = { url: String }

  open({ currentTarget }) {
    this.opener = currentTarget
    if (!this.dialogTarget.open) this.dialogTarget.showModal()
  }

  close() {
    this.dialogTarget.close()
  }

  // « close » est aussi émis par Échap : le focus revient au bouton qui a ouvert la fenêtre
  closed() {
    this.opener?.focus()
  }

  // Clic sur le fond sombre (le dialogue lui-même, pas son contenu)
  backdrop(event) {
    if (event.target === this.dialogTarget) this.close()
  }

  // Liste des chapitres : "" = tout le livre, une position = ce chapitre, "range" = la plage de la frise (inchangé)
  choose({ currentTarget }) {
    if (currentTarget.value !== "range") this.load(currentTarget.value)
  }

  // Précédent / suivant : data-position donne la cible ("" = tout le livre)
  go({ currentTarget }) {
    if (currentTarget.disabled || currentTarget.dataset.position === undefined) return
    this.load(currentTarget.dataset.position)
  }

  // La carte montre ce chapitre (ou le livre entier) ; sans position, la frise est déjà bonne : on referme seulement
  showOnMap({ currentTarget }) {
    const position = currentTarget.dataset.position
    if (position !== undefined) this.dispatch("map", { detail: { position } })
    this.close()
  }

  load(position) {
    const query = new URLSearchParams()
    if (position !== "") {
      query.set("from", position)
      query.set("to", position)
    }
    if (this.bookmarkActive) query.set("bookmark", "1")
    this.frameTarget.src = `${this.urlValue}?${query}`
  }

  get bookmarkActive() {
    return document.querySelector("[data-book-strip-target=bookmark]")?.getAttribute("aria-pressed") === "true"
  }
}
