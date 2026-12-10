import { Controller } from "@hotwired/stimulus"
import { driver } from "driver.js"

// Roman, le guide (shared/_roman_guide). L'aide s'ouvre depuis le bouton « Besoin d'aide ? » de la barre
// latérale (shared/_navbar, attribut data-roman-guide-trigger).
//  - Clic sur « Besoin d'aide ? », à tout moment et sur toutes les pages : la bulle d'aide s'ouvre à côté.
//  - Premier passage, sur ordinateur : le Prologue s'ouvre une fois (bienvenue, trois promesses ; « Plus tard » toujours visible),
//    puis la visite guidée éclaire les vrais boutons du menu, chapitre par chapitre (driver.js).
//  - « Montre-moi », dans la bulle d'aide : éclaire, l'un après l'autre, les éléments de la page qu'elle décrit.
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
const ROMAN_NUMERALS = ["I", "II", "III", "IV", "V", "VI", "VII", "VIII", "IX", "X"]

// ---------- La visite guidée : un chapitre par bouton du menu. Les boutons d'un livre (Discussion, Explorer…)
// n'existent que si un livre est ouvert : sans eux, leurs chapitres sont retirés et « Ton livre du moment »
// laisse place à « Ton premier livre ». Sélecteurs : les titres des liens de la barre latérale (shared/_navbar).
const VISIT = [
  { selector: "#app-sidebar [title='Bibliothèque']", title: "Ta bibliothèque",
    text: "Ouvre ta bibliothèque pour retrouver tes livres, en ajouter depuis le Catalogue ou importer ton propre PDF." },
  { selector: "#app-sidebar .nav-universe__book", title: "Ton livre du moment",
    text: "Retrouve ici le livre que tu explores. Clique sur son titre pour revenir à sa page.",
    fallback: { title: "Ton premier livre",
                text: "Ouvre un livre depuis ta bibliothèque : ses chemins de lecture apparaîtront ici, dans le menu." } },
  { selector: "#app-sidebar [title='Discussion']", title: "La discussion",
    text: "Pose une question sur un personnage, une scène ou un dénouement. Je réponds avec les mots du livre, sources à l'appui." },
  { selector: "#app-sidebar [title='Explorer']", title: "L'univers du livre",
    text: "Parcours la carte des personnages et des lieux, discute à côté, et imagine avec « Et si… ? » une autre trajectoire." },
  { selector: "#app-sidebar [title='Historique']", title: "Ton historique",
    text: "Reprends tes discussions et tes histoires là où tu les as laissées." },
  { selector: "#app-sidebar [title='Notifications']", title: "Les nouvelles",
    text: "Consulte ici les nouvelles de tes livres et de tes demandes." },
  { selector: "#app-sidebar [data-roman-guide-trigger]", title: "Je reste à tes côtés", epilogue: true,
    text: "Clique sur « Besoin d'aide ? » à tout moment : mon aide s'adapte à la page où tu te trouves, et « Montre-moi » te guide pas à pas, geste après geste." }
]

function escapeHtml(text) {
  const span = document.createElement("span")
  span.textContent = text ?? ""
  return span.innerHTML
}

// Un élément présent ET visible (sur téléphone, le menu est replié hors de l'écran)
function isVisible(element) {
  if (!element) return false
  const box = element.getBoundingClientRect()
  return box.width > 0 && box.height > 0 && box.right > 0 && box.left < window.innerWidth
}

// L'élément d'une étape de « Montre-moi » : le premier trouvé, ou le plus grand (pick: "largest")
function findTarget(step) {
  const found = [...document.querySelectorAll(step.target)].filter(isVisible)
  if (step.pick !== "largest") return found[0] || null
  // Taille de la forme seulement (sur la carte : le point, pas son nom), pour choisir le personnage principal
  const area = (element) => {
    const box = (element.querySelector(".graph-node__dot") || element).getBoundingClientRect()
    return box.width * box.height
  }
  return found.sort((a, b) => area(b) - area(a))[0] || null
}

// Le nom d'un élément éclairé, pour la consigne (« Clique sur « Phileas Fogg » »)
function nameOf(element) {
  return (element.getAttribute("aria-label") || element.textContent || "").trim().replace(/\s+/g, " ")
}

// Titre d'une bulle : le chapitre en petites capitales, puis son nom
function popoverTitle(chapter, title) {
  return `<span class="roman-tour__chapter">${escapeHtml(chapter)}</span>${escapeHtml(title)}`
}

// Le petit Roman de chaque bulle : son trait se redessine et son antenne frétille à chaque étape
const ROBOT_SVG = `<svg class="roman-tour__robot" viewBox="0 -42 190 220" aria-hidden="true" focusable="false">
  <g class="roman-tour__robot-antenna"><line x1="95" y1="36" x2="95" y2="6" pathLength="1"/><circle cx="95" cy="-6" r="10" pathLength="1"/></g>
  <line x1="12" y1="84" x2="30" y2="84" pathLength="1"/><line x1="160" y1="84" x2="178" y2="84" pathLength="1"/>
  <rect x="30" y="36" width="130" height="104" rx="32" pathLength="1"/>
  <circle class="roman-tour__robot-eye" cx="70" cy="86" r="9"/><circle class="roman-tour__robot-eye" cx="120" cy="86" r="9"/>
  <path d="M 78 112 Q 95 124 112 112" pathLength="1"/>
</svg>`

// Une visite driver.js aux couleurs de ROMAN (habillage : components/_roman_guide.scss, classe roman-tour)
function startTour(steps, { doneText, onDone } = {}) {
  // Première bulle : pas de « Précédent »
  if (steps[0]) steps[0].popover.showButtons = ["next", "close"]
  const tour = driver({
    steps,
    popoverClass: "roman-tour",
    showProgress: steps.length > 1,
    progressText: "{{current}} sur {{total}}",
    nextBtnText: "Suivant",
    prevBtnText: "Précédent",
    doneBtnText: doneText,
    closeBtnLabel: "Fermer",
    overlayColor: "#2E1A24",
    overlayOpacity: 0.55,
    stagePadding: 6,
    stageRadius: 12,
    smoothScroll: true,
    // Un clic à côté ne referme pas la visite : on la quitte avec la croix ou Échap (la carte, qui capture la
    // souris, faisait croire à un clic à côté et fermait tout)
    overlayClickBehavior: "none",
    // Les menus ouverts pendant une étape (ex. la liste des personnages) restent cliquables au-dessus du voile
    allowedElements: () => document.querySelectorAll(".dropdown-menu.show"),
    animate: !prefersReducedMotion(),
    // À chaque bulle : le petit Roman apparaît en tête, et le compagnon hoche la tête
    onPopoverRender: (popover) => {
      popover.wrapper.querySelector(".roman-tour__robot")?.remove()
      popover.title.insertAdjacentHTML("beforebegin", ROBOT_SVG)
      nod()
    },
    onDestroyed: () => onDone?.()
  })
  tour.drive()
  return tour
}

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
  static targets = ["bubble", "variant", "tuto", "step", "count", "prev", "next"]
  static values = { page: String, tour: Object }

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
    // Premier passage : le Prologue s'ouvre tout seul sur ordinateur seulement. Sur téléphone, il reste à portée de
    // main (« Besoin d'aide ? », puis « Revoir la visite ») sans s'imposer ; il n'est pas noté comme vu, pour
    // s'ouvrir normalement le jour où le lecteur vient sur ordinateur.
    if (!this.seen() && !window.matchMedia(MOBILE).matches) {
      this.openTuto()
    } else {
      this.callIfNew()
    }
  }

  disconnect() {
    this.tour?.destroy() // on change de page : la visite en cours se referme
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

  // L'aide qui correspond à l'écran : sur l'Explorer, l'onglet « Et si… ? » du chat oriente l'aide vers l'histoire
  // alternative (variante whatif, RomanGuideHelper#roman_page_variants)
  get variant() {
    const whatIf = document.querySelector(".explorer-chat__tab.is-active[data-explorer-tab='whatif']")
    return whatIf && this.tourValue.whatif ? "whatif" : "default"
  }

  open() {
    this.markHelpSeen()
    this.trigger?.classList.remove("is-calling")
    const variant = this.variant
    this.variantTargets.forEach((block) => { block.hidden = block.dataset.variant !== variant })
    this.bubbleTarget.setAttribute("aria-labelledby", `roman_guide_title_${variant}`)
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
      this.visitNext = true // fin du Prologue : la visite guidée commence dès que la fenêtre se ferme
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
    this.redrawAvatar()
    const last = this.stepTargets.length - 1
    this.stepTargets.forEach((step, i) => { step.hidden = i !== this.index })
    this.countTarget.textContent = `${this.index + 1} sur ${last + 1}`
    this.prevTarget.hidden = this.index === 0
    this.nextTarget.textContent = this.index === last ? "Commencer la visite →" : "Suivant →"
  }

  // Le Roman du Prologue se redessine à chaque page, comme une plume (components/_roman_guide.scss)
  redrawAvatar() {
    const avatar = this.tutoTarget.querySelector(".roman-tuto__avatar")
    if (!avatar || prefersReducedMotion()) return
    avatar.classList.remove("is-drawing")
    void avatar.getBoundingClientRect() // relance l'animation
    avatar.classList.add("is-drawing")
  }

  // Le Prologue se ferme (fin, « Plus tard » ou Échap) : on retient qu'il a été vu ; à la fin du Prologue, la
  // visite guidée commence, sinon Roman signale l'aide de la page
  remember() {
    try { localStorage.setItem(TUTO_SEEN, "1") } catch (e) {}
    if (this.visitNext) {
      this.visitNext = false
      this.startVisit()
    } else {
      this.callIfNew()
    }
  }

  // ---------- Visite guidée du menu (après le Prologue)
  startVisit() {
    const steps = []
    VISIT.forEach((chapter) => {
      const element = document.querySelector(chapter.selector)
      const text = element ? chapter : chapter.fallback
      if (!text) return // bouton absent (aucun livre ouvert) : le chapitre est retiré
      steps.push({ chapter, element: isVisible(element) ? element : null, text })
    })
    let number = 0
    const tourSteps = steps.map(({ chapter, element, text }) => {
      const name = chapter.epilogue ? "Épilogue" : `Chapitre ${ROMAN_NUMERALS[number++]}`
      const popover = { title: popoverTitle(name, text.title), description: escapeHtml(text.text), side: "right", align: "center" }
      return element ? { element, popover } : { popover }
    })
    this.tour = startTour(tourSteps, { doneText: "Bonne lecture !", onDone: () => { this.tour = null; this.callIfNew() } })
  }

  // ---------- « Montre-moi » : la bulle d'aide, élément par élément, sur la page elle-même
  async showMe() {
    this.close()
    const { title, steps = [] } = this.tourValue[this.variant] || {}
    if (!steps.length) return
    // Sur la carte : le héros du livre est recentré avant la visite, pour qu'il soit toujours visible
    const hero = steps.some((step) => step.pick === "main_character") ? await this.centerHero() : null
    const tourSteps = steps.map((step) => {
      const popover = { title: popoverTitle(title, step.what), description: escapeHtml(step.how) }
      // Côté choisi pour laisser voir la suite (driver.js change de côté s'il manque de place)
      if (step.side) popover.side = step.side
      if (step.align) popover.align = step.align
      let tourStep
      let name = ""
      const toggle = step.open ? document.querySelector(step.open) : null
      if (isVisible(toggle)) {
        // Un menu : « Montre-moi » l'ouvre et l'éclaire, pour qu'on choisisse directement dans la liste
        tourStep = { element: () => this.openMenu(step), popover }
      } else if (step.open && !step.opened) {
        // Le menu n'existe pas sur cet écran (ex. aucune suggestion pour l'instant)
        return step.optional ? null : { popover }
      } else {
        let element = step.pick === "main_character" && hero ? hero : (step.target ? findTarget(step) : null)
        if (!element) return step.optional ? null : { popover } // étape facultative : absente de cet écran
        name = nameOf(element)
        // L'élément est retrouvé au moment de l'étape : un clic précédent a pu redessiner la page (Turbo Stream)
        tourStep = { element: () => (element.isConnected ? element : (element = findTarget(step))), popover }
      }
      if (step.try) {
        // À toi de jouer : la consigne nomme l'élément éclairé. « Suivant » reste toujours disponible ; si le
        // lecteur fait le geste, l'étape suivante arrive d'elle-même (awaitGesture).
        const instruction = escapeHtml(step.try.replace("{name}", name))
        popover.description += `<span class="roman-tour__try"><span class="roman-tour__try-label">À toi de jouer</span>${instruction}</span>`
      }
      tourStep.onHighlighted = (highlighted) => {
        if (step.open) setTimeout(() => this.tour?.refresh(), 80) // le menu vient de s'ouvrir : on recadre
        if (step.try) this.awaitGesture(highlighted, step)
      }
      tourStep.onDeselected = () => { this.stopGesture(); this.menuStep = null }
      return tourStep
    }).filter(Boolean)
    if (!tourSteps.length) return
    this.tour = startTour(tourSteps, { doneText: "Compris", onDone: () => { this.stopGesture(); this.tour = null } })
  }

  // Le héros du livre : le personnage le plus cité de la carte (graph_controller.js), recentré à l'écran.
  // Repli : le plus gros point de la carte, s'il n'y a pas de personnage ou pas de carte.
  async centerHero() {
    const map = document.querySelector("[data-controller~='graph']")
    const graph = map && this.application.getControllerForElementAndIdentifier(map, "graph")
    const nodes = graph?.nodes ? [...graph.nodes.values()].filter((node) => node.element?.isConnected) : []
    const characters = nodes.filter((node) => node.type === "character")
    const hero = (characters.length ? characters : nodes).sort((a, b) => (b.mentions || 0) - (a.mentions || 0))[0]
    if (!hero) return findTarget({ target: ".graph-node", pick: "largest" })
    graph.centerOn?.(hero)
    await new Promise((resolve) => setTimeout(resolve, 450)) // le temps que la carte glisse
    return hero.element
  }

  // Ouvre le menu de l'étape (clic sur son bouton, comme le lecteur) une seule fois par étape, et renvoie l'élément à
  // éclairer. driver.js redemande l'élément à chaque recadrage : sans ce garde-fou, un menu refermé par le choix du
  // lecteur (ex. un point de départ envoyé) serait rouvert, puis refermé, en boucle.
  openMenu(step) {
    if (this.menuStep !== step) {
      this.menuStep = step
      if (!isVisible(document.querySelector(step.opened || step.target))) document.querySelector(step.open)?.click()
    }
    // Menu refermé ou remplacé (ex. nouvelles suggestions après une réponse) : on éclaire son bouton (l'ampoule)
    const target = document.querySelector(step.target)
    if (isVisible(target)) return target
    return document.querySelector(step.open) || document.querySelector(step.opened) || undefined
  }


  // Le geste demandé : un appui sur l'élément éclairé, relâché n'importe où (la carte capture le pointeur dès
  // l'appui : le clic n'arrive donc jamais sur le nom lui-même), ou Entrée / Espace au clavier.
  // step.done_on : le geste n'est réussi qu'en appuyant sur ce sous-élément (ex. un personnage de la liste ouverte).
  // L'élément de l'étape est reconnu par son sélecteur, pas seulement par l'élément éclairé au départ : une liste
  // remplacée entre-temps (Turbo Stream) compte aussi.
  awaitGesture(element, step = {}) {
    const doneOn = step.done_on
    this.stopGesture()
    if (!element) return
    const gesture = new AbortController()
    this.gesture = gesture
    const options = { capture: true, signal: gesture.signal }
    const inStep = (target) => element.contains(target) ||
      Boolean(step.target && target.closest?.(step.target)) || Boolean(step.open && target.closest?.(step.open))
    const hits = (target) => inStep(target) && (!doneOn || target.closest?.(doneOn))
    document.addEventListener("pointerdown", (event) => {
      if (!hits(event.target)) return
      window.addEventListener("pointerup", () => this.gestureDone(gesture), { ...options, once: true })
    }, options)
    document.addEventListener("keydown", (event) => {
      if ((event.key === "Enter" || event.key === " ") && hits(event.target)) this.gestureDone(gesture)
    }, options)
    // Un message envoyé depuis l'élément éclairé (Entrée ou bouton d'envoi) : le geste est fait
    document.addEventListener("submit", (event) => {
      if (inStep(event.target)) this.gestureDone(gesture)
    }, options)
  }

  stopGesture() {
    this.gesture?.abort()
    this.gesture = null
  }

  // Bravo : la consigne passe au vert, puis la visite avance (le temps de voir le résultat du geste)
  gestureDone(gesture) {
    if (gesture !== this.gesture) return
    this.stopGesture()
    document.querySelector(".driver-popover.roman-tour")?.classList.add("is-done")
    setTimeout(() => {
      const tour = this.tour
      if (!tour?.isActive()) return
      tour.hasNextStep() ? tour.moveNext() : tour.destroy()
    }, 900)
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
