import { Controller } from "@hotwired/stimulus"

// Roman 2.0 : choix des chapitres sur la frise du livre. Émet « book-strip:change » avec { from, to }, ou null
// pour le livre entier.
//  - clic : ce chapitre seul (re-clic : livre entier) ; Maj + clic : plage depuis le chapitre déjà choisi ;
//  - marque-page : un clic choisit « du début jusqu'à ce chapitre », ce que le lecteur a déjà lu.
export default class extends Controller {
  static targets = ["bar", "label", "summary", "clear", "bookmark", "help"]

  connect() {
    this.chapters = null
    this.bookmarkTarget.checked = false
    this.render()
    this.dispatch("ready")
  }

  // Barre de la frise, ou barre de présence d'une fiche d'entité
  pick(event) {
    const position = Number(event.currentTarget.dataset.position)
    const scope = this.chapters
    if (this.bookmarkTarget.checked) {
      this.change({ from: this.start, to: Math.max(position, this.start) })
    } else if (event.shiftKey && scope) {
      this.change({ from: Math.min(scope.from, position), to: Math.max(scope.to, position) })
    } else if (scope && scope.from === position && scope.to === position) {
      this.change(null)
    } else {
      this.change({ from: position, to: position })
    }
  }

  toggleBookmark() {
    if (this.bookmarkTarget.checked && this.chapters) {
      this.change({ from: this.start, to: Math.max(this.chapters.to, this.start) })
    } else {
      this.change(null)
    }
  }

  clear() {
    this.change(null)
  }

  change(scope) {
    const same = JSON.stringify(scope) === JSON.stringify(this.chapters)
    this.chapters = scope
    this.render()
    if (!same) this.dispatch("change", { detail: scope })
  }

  // Carte du lecteur : un trait sous chaque chapitre, d'autant plus marqué qu'il a été exploré
  showCoverage({ detail: { map } }) {
    const coverage = new Map((map?.chapters || []).map((chapter) => [chapter.position, chapter.coverage]))
    this.barTargets.forEach((bar) => {
      const part = coverage.get(Number(bar.dataset.position)) || 0
      bar.style.setProperty("--coverage", part === 0 ? 0 : Math.min(1, 0.2 + part * 2))
      bar.dataset.label ||= bar.title
      bar.title = map ? `${bar.dataset.label} · exploré à ${Math.round(100 * part)} %` : bar.dataset.label
    })
  }

  // Premier vrai chapitre : le préambule (table des matières) dévoile toute l'intrigue
  get start() {
    const first = this.barTargets.find((bar) => bar.dataset.preamble !== "true") || this.barTargets[0]
    return Number(first.dataset.position)
  }

  render() {
    const scope = this.chapters
    const bookmark = this.bookmarkTarget.checked
    this.barTargets.forEach((bar) => {
      const position = Number(bar.dataset.position)
      const chosen = scope !== null && position >= scope.from && position <= scope.to
      bar.classList.toggle("is-chosen", chosen)
      bar.classList.toggle("is-faded", scope !== null && !chosen)
      bar.setAttribute("aria-pressed", chosen)
    })
    const bar = (position) => this.barTargets.find((item) => Number(item.dataset.position) === position)
    const first = scope && bar(scope.from)
    const last = scope && bar(scope.to)
    this.labelTarget.textContent = !scope ? "Tout le livre"
      : first === last ? first.dataset.title
      : `${first.dataset.title} → ${last.dataset.title}`
    const summaryUrl = scope && first === last && first.dataset.summaryUrl
    this.summaryTarget.hidden = !summaryUrl
    if (summaryUrl) this.summaryTarget.href = summaryUrl
    this.clearTarget.hidden = !scope
    this.helpTarget.textContent = bookmark
      ? "Cliquez sur le dernier chapitre que vous avez lu."
      : "Clic : un chapitre · Maj + clic : une plage de chapitres"
  }
}
