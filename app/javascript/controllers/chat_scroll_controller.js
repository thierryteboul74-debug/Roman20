import { Controller } from "@hotwired/stimulus"

// Défilement de la zone des messages : tout ce qui change à l'écran reste visible.
// - À l'ouverture : on se place au début du dernier échange (la dernière question), pour lire depuis le début.
// - Question envoyée : elle monte en haut de la zone, avec « … réfléchit » juste en dessous.
// - Réponse qui s'écrit, puis ses actions (Copier, Sources) : la zone suit la fin du texte, pour qu'il ne
//   s'écrive jamais derrière la saisie ni sous le bouton « Suggestions ».
// - Le lecteur remonte (molette, doigt, clavier) : on cesse de suivre, il lit à son rythme ; on reprend s'il
//   redescend tout en bas, ou à sa question suivante.
// Le bouton « Suggestions » flotte au-dessus de la fin de la zone : quand il chevauche la colonne de lecture
// (tablette, téléphone), la zone réserve sa hauteur en bas pour que rien ne reste caché dessous.
const MARGIN = 16      // espace laissé sous le dernier élément visible
const BOTTOM_SLACK = 40 // « tout en bas » : à moins de 40 px de la fin

export default class extends Controller {
  connect() {
    this.following = false
    this.thread = this.element.querySelector("#messages") || this.element
    this.bottom = this.element.closest(".chat-app")?.querySelector(".chat-app__bottom")
    this.basePadding = parseFloat(getComputedStyle(this.element).paddingBottom) || 0

    this.reserveClearance()
    const lastQuestion = this.lastUserMessage()
    if (lastQuestion) this.scrollTo(lastQuestion, "auto")

    // Messages ajoutés, réponse qui s'écrit ou remplacée (Turbo Stream), actions ajoutées en fin de réponse
    this.observer = new MutationObserver(mutations => this.changed(mutations))
    this.observer.observe(this.element, { childList: true, subtree: true, characterData: true })
    // Bouton / pastille des suggestions (remplacés par Turbo) : leur place change la zone réservée
    if (this.bottom) {
      this.bottomObserver = new MutationObserver(() => this.schedule())
      this.bottomObserver.observe(this.bottom, { childList: true, subtree: true })
    }

    this.onIntent = this.onIntent.bind(this)
    this.onScroll = this.onScroll.bind(this)
    this.schedule = this.schedule.bind(this)
    ;["wheel", "touchmove", "keydown"].forEach(type => this.element.addEventListener(type, this.onIntent, { passive: true }))
    this.element.addEventListener("scroll", this.onScroll, { passive: true })
    window.addEventListener("resize", this.schedule)
    document.addEventListener("companion:docked", this.schedule)
  }

  disconnect() {
    this.observer?.disconnect()
    this.bottomObserver?.disconnect()
    ;["wheel", "touchmove", "keydown"].forEach(type => this.element.removeEventListener(type, this.onIntent))
    this.element.removeEventListener("scroll", this.onScroll)
    window.removeEventListener("resize", this.schedule)
    document.removeEventListener("companion:docked", this.schedule)
    cancelAnimationFrame(this.frame)
  }

  changed(mutations) {
    for (const mutation of mutations) {
      for (const node of mutation.addedNodes) {
        if (node.nodeType === Node.ELEMENT_NODE && node.classList.contains("message--user")) {
          this.pendingQuestion = node
          this.following = true
        }
      }
    }
    this.schedule()
  }

  // Une seule mise à jour par image : la question et la réponse en attente arrivent ensemble ; on attend que
  // les deux soient là avant de défiler (sinon le défilement s'arrête avant « … réfléchit »).
  schedule() {
    cancelAnimationFrame(this.frame)
    this.frame = requestAnimationFrame(() => this.update())
  }

  update() {
    this.reserveClearance()
    if (this.pendingQuestion) {
      const question = this.pendingQuestion
      this.pendingQuestion = null
      this.scrollTo(question, "smooth")
      // Si la réponse en attente ne tient pas sous la question, c'est elle qu'on montre
      this.revealEnd("smooth", this.questionTarget(question))
    } else if (this.following) {
      this.revealEnd("smooth")
    }
  }

  // Fait défiler juste assez pour que la fin du fil soit visible, au-dessus de la saisie et des suggestions
  // target : position de défilement visée (celle d'un défilement déjà lancé), par défaut la position actuelle
  revealEnd(behavior, target = this.element.scrollTop) {
    const last = this.thread.lastElementChild
    if (!last) return
    const area = this.element.getBoundingClientRect()
    const limit = Math.min(area.bottom - this.basePadding, this.coveredFrom() ?? Infinity) - MARGIN
    const lastBottom = last.getBoundingClientRect().bottom + (target - this.element.scrollTop)
    if (lastBottom <= limit) return
    this.element.scrollTo({ top: target + (lastBottom - limit), behavior })
  }

  // Haut d'écran où commencent les éléments flottants du bas (bouton / pastille des suggestions, compagnon de
  // lecture rangé en bas), s'ils chevauchent la colonne de lecture
  // Haut du compagnon de lecture lorsqu'il chevauche
// la colonne des messages.
// Les suggestions sont désormais intégrées à la saisie.
  coveredFrom() {
  const column = this.thread.getBoundingClientRect()
  const companion = this.dockedCompanion()

  if (!companion || !companion.height) return null

  const overlaps =
    companion.left < column.right &&
    companion.right > column.left

  return overlaps ? companion.top : null
  }

  // Place visée par le compagnon rangé en bas (pas sa place en cours de glissement, qui varie)
  dockedCompanion() {
    const companion = document.querySelector("#companion.is-docked")
    if (!companion) return null
    const left = parseFloat(companion.style.getPropertyValue("--companion-x"))
    const top = parseFloat(companion.style.getPropertyValue("--companion-y"))
    return { left, top, right: left + companion.offsetWidth, height: companion.offsetHeight }
  }

  // Réserve en bas de la zone la hauteur du bouton des suggestions quand il chevauche la colonne
  reserveClearance() {
    const covered = this.coveredFrom()
    const area = this.element.getBoundingClientRect()
    const extra = covered === null ? 0 : Math.max(0, Math.ceil(area.bottom - covered))
    const value = extra ? `${this.basePadding + extra}px` : ""
    if (this.element.style.paddingBottom !== value) this.element.style.paddingBottom = value
  }

  // Le lecteur fait défiler lui-même : on cesse de suivre la réponse
  onIntent(event) {
    if (event.type === "keydown" && !["ArrowUp", "PageUp", "Home", " "].includes(event.key)) return
    if (event.type === "wheel" && event.deltaY > 0) return
    this.following = false
  }

  // Redescendu tout en bas : on suit de nouveau. Seulement en descendant : en remontant à la molette, le
  // défilement animé passe d'abord par le bas et ne doit pas relancer le suivi.
  onScroll() {
    const { scrollTop, scrollHeight, clientHeight } = this.element
    const goingDown = scrollTop > (this.lastScrollTop ?? scrollTop)
    this.lastScrollTop = scrollTop
    if (goingDown && scrollHeight - scrollTop - clientHeight <= BOTTOM_SLACK) this.following = true
  }

  lastUserMessage() {
    const questions = this.element.querySelectorAll(".message--user")
    return questions[questions.length - 1]
  }

  questionTarget(element) {
    const max = this.element.scrollHeight - this.element.clientHeight
    return Math.min(max, element.getBoundingClientRect().top - this.element.getBoundingClientRect().top + this.element.scrollTop - 8)
  }

  // Fait défiler la zone pour que l'élément apparaisse en haut
  scrollTo(element, behavior) {
    this.element.scrollTo({ top: this.questionTarget(element), behavior })
  }
}
