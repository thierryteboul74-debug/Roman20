import { Controller } from "@hotwired/stimulus"

// Roman, le guide (shared/_roman_guide). Le compagnon de lecture (shared/_companion) devient cliquable,
// sans toucher à son code : ce contrôleur lui donne un rôle de bouton et écoute ses clics.
//  - Clic (ou Entrée / Espace) sur Roman, à tout moment et sur toutes les pages : la bulle d'aide s'ouvre.
//  - Premier passage : le tuto d'accueil s'ouvre une fois ; « Passer » est toujours visible.
//  - Sollicitation : sur une page dont l'aide n'a jamais été ouverte, l'antenne de Roman frétille et un petit
//    point (classe is-calling), jusqu'à ce que le lecteur clique sur lui.
//  - Animations, sur toutes les pages : dessin à chaque arrivée sur une page, clignement, antenne allumée quand il
//    réfléchit, hochement quand une réponse arrive, antenne qui frétille au survol, regard qui suit le curseur.
//  - Mémoire (tuto vu, pages déjà expliquées) : le navigateur (localStorage), sans migration.
//
// Le compagnon est conservé d'une page à l'autre (data-turbo-permanent) : les clics sont écoutés sur le
// document (délégation) et une seule instance de ce contrôleur répond, la plus récente.
const TUTO_SEEN = "roman.tutoSeen"
const HELP_SEEN = "roman.helpSeen"
const MARGIN = 12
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

  get active() {
    return window.romanGuide === this && this.element.isConnected
  }

  prepareCompanion() {
    const companion = this.companion
    if (!companion) return
    companion.classList.add("is-guide")
    companion.removeAttribute("aria-hidden")
    companion.setAttribute("role", "button")
    companion.setAttribute("tabindex", "0")
    companion.setAttribute("aria-label", "Roman : aide de cette page")
    companion.setAttribute("title", "Besoin d'aide ?")
    companion.setAttribute("aria-expanded", "false")
    companion.classList.remove("is-calling")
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
    if (event.target.closest?.("#companion")) {
      this.toggle()
    } else if (!this.bubbleTarget.hidden && !this.bubbleTarget.contains(event.target)) {
      this.close()
    }
  }

  handleKeydown(event) {
    if (!this.active) return
    if (event.key === "Escape") {
      this.close()
    } else if ((event.key === "Enter" || event.key === " ") && document.activeElement === this.companion) {
      event.preventDefault()
      this.toggle()
    }
  }

  // ---------- Bulle d'aide
  toggle() {
    this.bubbleTarget.hidden ? this.open() : this.close()
  }

  open() {
    this.markHelpSeen()
    this.companion?.classList.remove("is-calling")
    this.bubbleTarget.hidden = false
    this.place()
    this.companion?.setAttribute("aria-expanded", "true")
    this.bubbleTarget.focus({ preventScroll: true })
  }

  close() {
    if (this.bubbleTarget.hidden) return
    this.bubbleTarget.hidden = true
    this.companion?.setAttribute("aria-expanded", "false")
  }

  // Sous Roman (ou au-dessus s'il n'y a pas la place), sans jamais sortir de l'écran
  place() {
    const bubble = this.bubbleTarget
    const box = this.companion?.getBoundingClientRect()
    const width = bubble.offsetWidth
    const height = bubble.offsetHeight
    let left = box ? box.right - width : window.innerWidth - width - MARGIN
    let top = box ? box.bottom + 10 : 80
    if (top + height > window.innerHeight - MARGIN) top = (box ? box.top : 80) - height - 10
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

  // ---------- Sollicitation : Roman saute une fois et garde un point sur une page encore jamais expliquée
  callIfNew() {
    const companion = this.companion
    if (!companion || !this.pageValue || this.helpSeenPages().includes(this.pageValue)) return
    companion.classList.remove("is-calling")
    void companion.offsetWidth // relance l'animation de l'antenne
    companion.classList.add("is-calling")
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
