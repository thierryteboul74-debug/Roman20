import { Controller } from "@hotwired/stimulus"

// Recherche dynamique dans le catalogue Roman 2.0
export default class extends Controller {
  static targets = ["input", "item", "count", "empty"]

  connect() {
    this.filter()
  }

  // Filtrage des livres
  filter() {
    const query = this.normalize(this.inputTarget.value)
    const words = query.split(/\s+/).filter(Boolean)

    let visibleCount = 0

    this.itemTargets.forEach((item) => {
      const title = item.dataset.title || ""
      const author = item.dataset.author || ""
      const genres = item.dataset.genres || ""

      // Regroupe les informations recherchables
      const content = this.normalize(
        `${title} ${author} ${genres}`
      )

      // Vérifie que chaque mot recherché est présent
      const matches = words.every((word) =>
        content.includes(word)
      )

      // Affiche ou masque la carte
      item.classList.toggle("d-none", !matches)

      if (matches) {
        visibleCount++
      }
    })

    // Actualise le compteur de résultats
    this.countTarget.textContent =
      `${visibleCount} ${visibleCount > 1 ? "livres" : "livre"}`

    // Affiche un message si aucun livre ne correspond
    this.emptyTarget.classList.toggle(
      "d-none",
      visibleCount > 0 || this.itemTargets.length === 0
    )
  }

  // Efface la recherche
  clear() {
    this.inputTarget.value = ""
    this.filter()
    this.inputTarget.focus()
  }

  // Ignore les accents, les majuscules et les espaces superflus
  normalize(text) {
    return text
      .toLowerCase()
      .normalize("NFD")
      .replace(/[\u0300-\u036f]/g, "")
      .trim()
  }
}
