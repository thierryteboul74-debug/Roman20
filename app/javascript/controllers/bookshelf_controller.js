import { Controller } from "@hotwired/stimulus"
// Étagère de livres (page Bibliothèque).
// Le livre du milieu est grand, les autres sont plus petits et inclinés sur les côtés.
// On change de livre avec les flèches, les touches ← →, ou en cliquant sur une couverture.
// Cliquer sur la couverture du milieu ouvre la page du livre (c'est un lien).
export default class extends Controller {
  static targets = ["item", "title", "meta", "previousButton", "nextButton"]
  connect() {
    // On commence au milieu de l'étagère
    this.index = Math.floor((this.itemTargets.length - 1) / 2)
    this.render()
  }
  previous() {
    this.select(this.index - 1)
  }
  next() {
    this.select(this.index + 1)
  }
  // Clic sur une couverture : si ce n'est pas celle du milieu, on la met au milieu
  pick(event) {
    const position = this.itemTargets.indexOf(event.currentTarget)
    if (position === this.index) return // on laisse le lien ouvrir la page du livre
    event.preventDefault()
    this.select(position)
  }
  keydown(event) {
    if (event.key === "ArrowLeft") {
      event.preventDefault()
      this.previous()
    } else if (event.key === "ArrowRight") {
      event.preventDefault()
      this.next()
    }
  }
  // Garde la position entre le premier et le dernier livre
  select(position) {
    const last = this.itemTargets.length - 1
    this.index = Math.max(0, Math.min(last, position))
    this.render()
  }
  render() {
    this.itemTargets.forEach((item, position) => {
      const gap = position - this.index // 0 = au milieu, -1 = à gauche du milieu, 1 = à droite
      const distance = Math.abs(gap)
      const scale = gap === 0 ? 1.2 : 0.85
      const tilt = Math.sign(gap) * -18
      item.style.transform = `translateX(${gap * 55}%) rotateY(${tilt}deg) scale(${scale})`
      item.style.zIndex = 10 - distance
      item.style.opacity = distance > 3 ? 0 : 1
      item.style.pointerEvents = distance > 3 ? "none" : "auto"
      item.setAttribute("aria-current", gap === 0 ? "true" : "false")
    })
    // Titre et auteur du livre du milieu, sous l'étagère
    const current = this.itemTargets[this.index]
    this.titleTarget.textContent = current.dataset.title
    this.metaTarget.textContent = current.dataset.meta
    this.previousButtonTarget.disabled = this.index === 0
    this.nextButtonTarget.disabled = this.index === this.itemTargets.length - 1
  }
}
