import { Controller } from "@hotwired/stimulus"

// Roman, le guide (shared/_roman_guide). L'aide s'ouvre depuis le bouton « Besoin d'aide ? » de la barre
// latérale (shared/_navbar, attribut data-roman-guide-trigger).
//  - Clic sur « Besoin d'aide ? », à tout moment et sur toutes les pages : la bulle d'aide s'ouvre à côté.
//  - Premier passage : le tuto d'accueil s'ouvre une fois ; « Passer » est toujours visible.
//  - Sollicitation : sur une page dont l'aide n'a jamais été ouverte, un petit point s'affiche sur le bouton
//    (classe is-calling), jusqu'à ce que le lecteur l'ouvre.
//  - Animations du compagnon de lecture (shared/_companion), là où il est affiché : dessin à chaque arrivée sur
//    une page, hochement quand une réponse arrive, regard qui suit le curseur.
//  - Mémoire (tuto vu, pages déjà expliquées) : le navigateur (localStorage), sans migration.
//
// Les clics sont écoutés sur le document (délégation) et une seule instance de ce contrôleur répond, la plus récente.
const TUTO_SEEN = "roman.tutoSeen"
const HELP_SEEN = "roman.helpSeen"
const MARGIN = 12
const MOBILE = "(max-width: 767.98px)"
const LOOK = 9 // déplacement maximal des yeux, en unités du dessin de Roman

// ---------- Animations permanentes : installées UNE seule fois pour toute la visite.
// Roman survit aux changements de page (data-turbo-permanent) ; ces écouteurs aussi, quelle que soit la page.
let animationsInstalled = false

function prefersReducedMotion() {
  return window.matchMedia("(prefers-reduced-motion: reduce)").matches
}

// Il te regarde : les yeux suivent le curseur (souris seulement, une mise à jour par image)
function lookAt(pointer) {
  const companion = document.getElementById("companion")
  if (!companion || prefersReducedMotion()) return
  const box = companion.getBoundingClientRect()
  const dx = pointer.x - (box.left + box.width / 2)
  const dy = pointer.y - (box.top + box.height / 2)
  const distance = Math.hypot(dx, dy) || 1
  const reach = Math.min(1, distance / 300) // plus le curseur est loin, plus il tourne les yeux
  companion.style.setProperty("--roman-look-x", `${((dx / distance) * LOOK * reach).toFixed(1)}px`)
  companion.style.setProperty("--roman-look-y", `${((dy / distance) * LOOK * 0.6 * reach).toFixed(1)}px`)
}

// Hochement : l'humeur « réfléchit » se termine, la réponse vient d'arriver
function nod() {
  const companion = document.getElementById("companion")
  if (!companion || prefersReducedMotion()) return
  companion.classList.remove("is-nodding")
  void companion.offsetWidth
  companion.classList.add("is-nodding")
  setTimeout(() => companion.classList.remove("is-nodding"), 700)
}

function installAnimations() {
  if (animationsInstalled) return
  animationsInstalled = true

  // Phase de capture : le regard suit le curseur même si une page bloque la propagation (glisser, carrousel…)
  if (window.matchMedia("(pointer: fine)").matches) {
    let frame = null
    let pointer = null
    document.addEventListener("pointermove", (event) => {
      pointer = { x: event.clientX, y: event.clientY }
      if (!frame) frame = requestAnimationFrame(() => { frame = null; lookAt(pointer) })
    }, { capture: true, passive: true })
  }

  const svg = document.querySelector("#companion .companion__svg")
  if (!svg) return
  let previous = svg.dataset.state
  new MutationObserver(() => {
    const current = svg.dataset.state
    if (previous === "thinking" && current !== "thinking" && current !== "confused") nod()
    previous = current
  }).observe(svg, { attributes: true, attributeFilter: ["data-state"] })
}

export default class extends Controller {
  static targets = ["bubble", "tuto", "step", "count", "prev", "next"]
  static values = { page: String }

  connect() {
    window.romanGuide = this
    this.index = 0
    this.onClick = (event) => this.handleClick(event)
    this.onKeydown = (event) => this.handleKeydown(event)
    document.addEventListener("click", this.onClick)
    document.addEventListener("keydown", this.onKeydown)
    this.prepareCompanion()
    installAnimations()

    // Pas pendant l'aperçu d'une page en cache (Turbo) : seulement sur la vraie page
    if (document.documentElement.hasAttribute("data-turbo-preview")) return
    this.draw()
    if (!this.seen()) {
      this.openTuto()
    } else {
      this.callIfNew()
    }
  }

  disconnect() {
    document.removeEventListener("click", this.onClick)
    document.removeEventListener("keydown", this.onKeydown)
    clearTimeout(this.drawTimer)
    if (window.romanGuide === this) window.romanGuide = null
  }

  // Le compagnon, tel qu'il est maintenant dans la page (il survit aux changements de page)
  get companion() {
    return document.getElementById("companion")
  }

  // Le bouton « Besoin d'aide ? » de la barre latérale
  get trigger() {
    return document.querySelector("[data-roman-guide-trigger]")
  }

  get active() {
    return window.romanGuide === this && this.element.isConnected
  }

  // Le compagnon reste décoratif : la classe is-guide active seulement ses animations (regard, survol)
  prepareCompanion() {
    this.companion?.classList.add("is-guide")
    this.trigger?.classList.remove("is-calling")
  }

  // À chaque arrivée sur une page : le trait de Roman se dessine, comme une plume (companion.scss)
  draw() {
    const companion = this.companion
    if (!companion) return
    clearTimeout(this.drawTimer)
    companion.classList.remove("is-drawing")
    void companion.offsetWidth // relance l'animation
    companion.classList.add("is-drawing")
    this.drawTimer = setTimeout(() => companion.classList.remove("is-drawing"), 1600)
  }

  handleClick(event) {
    if (!this.active) return
    if (event.target.closest?.("[data-roman-guide-trigger]")) {
      this.toggle()
    } else if (!this.bubbleTarget.hidden && !this.bubbleTarget.contains(event.target)) {
      this.close()
    }
  }

  handleKeydown(event) {
    if (!this.active) return
    if (event.key === "Escape") this.close()
  }

  // ---------- Bulle d'aide
  toggle() {
    this.bubbleTarget.hidden ? this.open() : this.close()
  }

  open() {
    this.markHelpSeen()
    this.trigger?.classList.remove("is-calling")
    this.bubbleTarget.hidden = false
    this.place()
    this.trigger?.setAttribute("aria-expanded", "true")
    this.bubbleTarget.focus({ preventScroll: true })
  }

  close() {
    if (this.bubbleTarget.hidden) return
    this.bubbleTarget.hidden = true
    this.trigger?.setAttribute("aria-expanded", "false")
  }

  // À droite du bouton « Besoin d'aide ? », alignée sur son bas ; sur téléphone (tiroir refermé), en bas de
  // l'écran, centrée. Jamais hors de l'écran.
  place() {
    const bubble = this.bubbleTarget
    const width = bubble.offsetWidth
    const height = bubble.offsetHeight
    const box = this.trigger?.getBoundingClientRect()
    const beside = box?.width && !window.matchMedia(MOBILE).matches
    let left = beside ? box.right + 12 : (window.innerWidth - width) / 2
    let top = beside ? box.bottom - height : window.innerHeight - height - MARGIN
    left = Math.min(Math.max(MARGIN, left), window.innerWidth - width - MARGIN)
    top = Math.min(Math.max(MARGIN, top), window.innerHeight - height - MARGIN)
    bubble.style.left = `${left}px`
    bubble.style.top = `${top}px`
  }

  // ---------- Tuto d'accueil
  openTuto() {
    this.close()
    this.index = 0
    this.render()
    if (!this.tutoTarget.open) this.tutoTarget.showModal()
  }

  next() {
    if (this.index < this.stepTargets.length - 1) {
      this.index += 1
      this.render()
    } else {
      this.tutoTarget.close()
    }
  }

  prev() {
    if (this.index === 0) return
    this.index -= 1
    this.render()
  }

  skip() {
    this.tutoTarget.close()
  }

  render() {
    const last = this.stepTargets.length - 1
    this.stepTargets.forEach((step, i) => { step.hidden = i !== this.index })
    this.countTarget.textContent = `${this.index + 1} sur ${last + 1}`
    this.prevTarget.hidden = this.index === 0
    this.nextTarget.textContent = this.index === last ? "C'est parti" : "Suivant →"
  }

  // Le tuto se ferme (fin, « Passer » ou Échap) : on retient qu'il a été vu, puis Roman signale l'aide de la page
  remember() {
    try { localStorage.setItem(TUTO_SEEN, "1") } catch (e) {}
    this.callIfNew()
  }

  // Si le navigateur bloque le stockage, on ne réaffiche pas le tuto à chaque page
  seen() {
    try { return localStorage.getItem(TUTO_SEEN) === "1" } catch (e) { return true }
  }

  // ---------- Sollicitation : un point sur « Besoin d'aide ? » pour une page encore jamais expliquée
  callIfNew() {
    const trigger = this.trigger
    if (!trigger || !this.pageValue || this.helpSeenPages().includes(this.pageValue)) return
    trigger.classList.remove("is-calling")
    void trigger.offsetWidth // relance l'animation du point
    trigger.classList.add("is-calling")
  }

  markHelpSeen() {
    const pages = this.helpSeenPages()
    if (!this.pageValue || pages.includes(this.pageValue)) return
    try { localStorage.setItem(HELP_SEEN, JSON.stringify([...pages, this.pageValue])) } catch (e) {}
  }

  helpSeenPages() {
    try { return JSON.parse(localStorage.getItem(HELP_SEEN)) || [] } catch (e) { return [] }
  }
}
