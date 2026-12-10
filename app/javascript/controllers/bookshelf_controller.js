import { Controller } from "@hotwired/stimulus"

// Carrousel circulaire 3D — Roman 2.0
export default class extends Controller {
  static targets = [
    "item",
    "title",
    "author",
    "themes",
    "previousButton",
    "nextButton"
  ]

  connect() {
    // Paramètres du carrousel
    this.radius = 1.00
    this.depth = 0.50
    this.size = 0.86
    this.focus = 1.61

    // Livre sélectionné au démarrage
    this.index = 0

    // Gestion du glissement
    this.startX = null
    this.dragged = false

    this.render()
  }

  // Bibliothèque rafraîchie après un ajout ou un retrait : les livres ont pu changer
  refresh() {
    const count = this.itemTargets.length
    if (count > 0) this.index = Math.min(this.index, count - 1)
    this.render()
  }

  previous() {
    this.select(this.index - 1)
  }

  next() {
    this.select(this.index + 1)
  }

  // Sélection d'un livre
  pick(event) {
    if (this.dragged) {
      event.preventDefault()
      return
    }

    const position = this.itemTargets.indexOf(event.currentTarget)

    // Le livre central ouvre sa fiche
    if (position === this.index) return

    event.preventDefault()
    this.select(position)
  }

  // Navigation au clavier
  keydown(event) {
    if (event.key === "ArrowLeft") {
      event.preventDefault()
      this.previous()
    } else if (event.key === "ArrowRight") {
      event.preventDefault()
      this.next()
    }
  }

  // Rotation infinie
  select(position) {
    const count = this.itemTargets.length

    if (count === 0) return

    this.index = ((position % count) + count) % count

    this.render()
  }

  // Début du glissement
  start(event) {
    this.startX = event.clientX
    this.dragged = false
  }

  // Fin du glissement
  end(event) {
    if (this.startX === null) return

    const delta = this.startX - event.clientX

    if (Math.abs(delta) > 15) {
      this.dragged = true

      const steps = Math.max(
        1,
        Math.round(Math.abs(delta) / 35)
      )

      this.select(
        this.index + Math.sign(delta) * steps
      )
    }

    this.startX = null
  }

  cancel() {
    this.startX = null
    this.dragged = false
  }

  // Positionnement des livres sur le cercle
  render() {
    const count = this.itemTargets.length

    if (count === 0) return

    const radius =
      Math.min(this.element.clientWidth * 0.44, 350)
      * this.radius

    const angleStep = (2 * Math.PI) / count

    this.itemTargets.forEach((item, position) => {
      const angle = (position - this.index) * angleStep

      const selected = position === this.index

      // Profondeur : 0 = arrière, 1 = avant
      const d = (Math.cos(angle) + 1) / 2

      // Position horizontale
      const x = Math.sin(angle) * radius

      // Position verticale
      const y =
        -115 * (1 - d) * this.depth
        + (selected ? 18 : 0)

      // Taille du livre
      const scale =
        (1.3 - 0.85 * (1 - d) * this.depth)
        * this.size
        * (selected ? this.focus : 1)

      // Inclinaison
      const tilt = -Math.sin(angle) * 35

      // Transparence
      const opacity = selected
        ? 1
        : 1 - 0.65 * (1 - d) * this.depth

      // Flou des livres à l'arrière
      const blur = (1 - d) * 1.1 * this.depth

      // Saturation des couleurs
      const saturation =
        1 - 0.5 * (1 - d) * this.depth

      // Application des transformations
      item.style.transform = `
        translate(-50%, -50%)
        translate(${x}px, ${y}px)
        scale(${scale})
        perspective(900px)
        rotateY(${tilt}deg)
      `

      item.style.zIndex = selected
        ? 2000
        : Math.round(d * 1000)

      item.style.opacity = opacity

      item.style.filter = selected
        ? "none"
        : `blur(${blur}px) saturate(${saturation})`

      item.style.pointerEvents = "auto"

      item.classList.toggle("is-selected", selected)

      item.setAttribute(
        "aria-current",
        selected ? "true" : "false"
      )
    })

    // Informations du livre sélectionné
    const current = this.itemTargets[this.index]

    this.titleTarget.textContent = current.dataset.title
    this.authorTarget.textContent = current.dataset.author
    this.themesTarget.textContent = current.dataset.themes

    // Les flèches restent actives grâce à la rotation infinie
    this.previousButtonTarget.disabled = count <= 1
    this.nextButtonTarget.disabled = count <= 1
  }
}
