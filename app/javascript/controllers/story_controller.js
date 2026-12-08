import { Controller } from "@hotwired/stimulus"

// « Le récit » (stories/show, fenêtre « Résumé de l'histoire ») : plusieurs chapitres choisis sur la frise, un résumé à la fois.
// Flèches (ou ← → au clavier quand la zone a le focus) pour passer d'un chapitre à l'autre.
export default class extends Controller {
  static targets = ["chapter", "previous", "next", "count", "title"]
  static values = { index: Number }

  connect() {
    this.onKey = (event) => {
      if (!this.element.contains(document.activeElement)) return
      if (event.key === "ArrowLeft") this.previous()
      if (event.key === "ArrowRight") this.next()
    }
    document.addEventListener("keydown", this.onKey)
  }

  disconnect() {
    document.removeEventListener("keydown", this.onKey)
  }

  previous() { this.indexValue = Math.max(0, this.indexValue - 1) }
  next() { this.indexValue = Math.min(this.chapterTargets.length - 1, this.indexValue + 1) }

  indexValueChanged() {
    const index = this.indexValue
    this.chapterTargets.forEach((chapter, i) => { chapter.hidden = i !== index })
    this.titleTarget.textContent = this.chapterTargets[index]?.dataset.title || ""
    this.previousTarget.disabled = index === 0
    this.nextTarget.disabled = index === this.chapterTargets.length - 1
    this.countTarget.textContent = `${index + 1} / ${this.chapterTargets.length}`
    this.element.closest(".story-modal__body")?.scrollTo({ top: 0 })
  }
}
