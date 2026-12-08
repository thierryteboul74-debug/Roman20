import { Controller } from "@hotwired/stimulus"

// Compagnon de lecture (shared/_companion) : un seul avatar pour toute l'application, conservé d'une page
// à l'autre (data-turbo-permanent). Ce contrôleur décide OÙ il se tient et CE QU'IL EXPRIME.
//
// Place, selon l'activité :
//   - Chat : à côté de la dernière réponse. Dans la marge gauche s'il y a la place, sinon logé devant le nom
//     de qui répond (classe is-companion-host sur la réponse). Il reste dans la zone de lecture visible.
//   - Explorer : dans l'en-tête du chat de la page (emplacement data-companion-slot), tant qu'il est visible.
//   - Ailleurs : en haut à droite (en bas à droite sur téléphone), fixe quel que soit le défilement.
//
// États : thinking (une réponse se prépare) > réaction passagère (joy : clic dans le graphe ; surprise :
// une suite What If arrive ; confused : la réponse dit qu'il n'y a rien dans le texte) > sleepy (longue
// inactivité) > neutral. Toutes les réactions sont passagères : il revient toujours à l'état de fond.
const GAP = 16
const EDGE = 20
const MOBILE = 767.98
const FOLLOW_MS = 900 // durée la plus longue d'une transition de mise en page
const REACTIONS = { joy: 2200, surprise: 2600, confused: 2600 }

export default class extends Controller {
  static targets = ["svg"]
  static values = { noAnswer: String, idleSeconds: { type: Number, default: 120 } }

  connect() {
    this.reaction = null
    this.sleeping = false
    this.wasBusy = false
    this.schedule = this.schedule.bind(this)
    this.onScroll = this.onScroll.bind(this)
    this.onLayout = this.onLayout.bind(this)
    this.onActivity = this.onActivity.bind(this)
    this.onGraph = () => this.react("joy")

    this.observer = new MutationObserver(this.schedule)
    this.observer.observe(document.body, { childList: true, subtree: true, attributes: true, attributeFilter: ["disabled"] })
    // Barre latérale repliée / dépliée, tiroir de l'historique : classes posées sur <html>
    this.layoutObserver = new MutationObserver(this.onLayout)
    this.layoutObserver.observe(document.documentElement, { attributes: true, attributeFilter: ["class"] })
    // Largeur de la zone de contenu ou de la colonne de lecture (pas la hauteur : elle grandit à chaque mot
    // d'une réponse qui s'écrit, et l'avatar doit alors glisser, pas sauter)
    this.widths = new WeakMap()
    this.resizeObserver = new ResizeObserver(entries => {
      const changed = entries.filter(({ target, contentRect }) => {
        const before = this.widths.get(target)
        this.widths.set(target, Math.round(contentRect.width))
        return before !== undefined && before !== Math.round(contentRect.width)
      })
      if (changed.length) this.onLayout()
    })
    window.addEventListener("resize", this.onLayout)
    document.addEventListener("scroll", this.onScroll, { capture: true, passive: true })
    document.addEventListener("turbo:load", this.schedule)
    document.addEventListener("graph:opened", this.onGraph)
    document.addEventListener("graph:expanded", this.onGraph)
    ;["pointermove", "pointerdown", "keydown", "wheel", "touchstart"].forEach(type =>
      document.addEventListener(type, this.onActivity, { passive: true }))
    this.armIdle()
    this.refresh()
  }

  disconnect() {
    this.observer?.disconnect()
    this.layoutObserver?.disconnect()
    this.resizeObserver?.disconnect()
    window.removeEventListener("resize", this.onLayout)
    document.removeEventListener("scroll", this.onScroll, { capture: true })
    document.removeEventListener("turbo:load", this.schedule)
    document.removeEventListener("graph:opened", this.onGraph)
    document.removeEventListener("graph:expanded", this.onGraph)
    ;["pointermove", "pointerdown", "keydown", "wheel", "touchstart"].forEach(type =>
      document.removeEventListener(type, this.onActivity))
    clearTimeout(this.idleTimer)
    clearTimeout(this.reactionTimer)
    clearTimeout(this.trackingTimer)
    cancelAnimationFrame(this.frame)
    cancelAnimationFrame(this.followFrame)
  }

  // Une mise à jour par image, quel que soit le nombre de changements (réponse qui s'écrit)
  schedule() {
    cancelAnimationFrame(this.frame)
    this.frame = requestAnimationFrame(() => this.refresh())
  }

  refresh() {
    this.updateState()
    this.place()
  }

  // Défilement : l'avatar suit sans délai, puis retrouve son glissement
  onScroll() {
    this.track(150)
    this.schedule()
  }

  // La mise en page change (barre latérale, tiroir, fenêtre) : l'avatar se recale sans glisser, pour ne jamais
  // traverser ni recouvrir la barre latérale ou le texte, et suit les transitions éventuelles jusqu'à leur fin.
  onLayout() {
    this.track(FOLLOW_MS + 100)
    const until = performance.now() + FOLLOW_MS
    cancelAnimationFrame(this.followFrame)
    const follow = () => {
      this.place()
      if (performance.now() < until) this.followFrame = requestAnimationFrame(follow)
    }
    follow()
  }

  track(ms) {
    this.element.classList.add("is-tracking")
    clearTimeout(this.trackingTimer)
    this.trackingTimer = setTimeout(() => this.element.classList.remove("is-tracking"), ms)
  }

  // Éléments dont la taille commande la place de l'avatar (renouvelés à chaque page)
  watchSizes() {
    const targets = [document.querySelector(".app-main"), document.querySelector("#messages")].filter(Boolean)
    if (targets.length === this.watched?.length && targets.every((t, i) => t === this.watched[i])) return
    this.resizeObserver.disconnect()
    targets.forEach(target => this.resizeObserver.observe(target))
    this.watched = targets
  }

  // ---- Place

  place() {
    this.watchSizes()
    const chat = document.querySelector(".chat-app")
    const spot = chat ? this.chatSpot(chat) : null
    this.setHost(spot?.host || null)
    // Rangé en bas ou non : la zone des messages réserve (ou libère) sa bande (chat_scroll_controller)
    if (this.element.classList.contains("is-docked") !== !!spot?.docked) {
      this.element.classList.toggle("is-docked", !!spot?.docked)
      document.dispatchEvent(new CustomEvent("companion:docked"))
    }
    const { x, y } = spot || this.slotSpot() || this.cornerSpot()
    this.element.style.setProperty("--companion-x", `${Math.round(x)}px`)
    this.element.style.setProperty("--companion-y", `${Math.round(y)}px`)
    this.element.classList.add("is-placed")
  }

  // Emplacement réservé par la page (chat de l'Explorer), s'il est entièrement à l'écran
  slotSpot() {
    const slot = document.querySelector("[data-companion-slot]")
    const rect = slot?.getBoundingClientRect()
    if (!rect?.width || rect.top < 0 || rect.bottom > window.innerHeight) return null
    return { x: rect.left, y: rect.top + (rect.height - this.element.offsetHeight) / 2 }
  }

  cornerSpot() {
    const { offsetWidth: w, offsetHeight: h } = this.element
    const mobile = window.innerWidth <= MOBILE
    return { x: window.innerWidth - w - EDGE, y: mobile ? window.innerHeight - h - EDGE : EDGE - 4 }
  }

  // À côté de la dernière réponse (ou de l'accueil d'une conversation vide), dans la zone de lecture visible
  chatSpot(chat) {
    const { offsetWidth: w, offsetHeight: h } = this.element
    const thread = chat.querySelector("#messages")
    const area = chat.querySelector(".chat-app__messages")
    const main = chat.querySelector(".chat-app__main")
    if (!thread || !area || !main) return null

    const answers = thread.querySelectorAll(".message--assistant")
    const answer = answers[answers.length - 1]
    const anchor = answer || thread.querySelector("#welcome")
    if (!anchor) return null

    const box = area.getBoundingClientRect()
    const column = thread.getBoundingClientRect()
    const clampY = y => Math.min(Math.max(y, box.top + 8), box.bottom - h - 8)
    const margin = column.left - main.getBoundingClientRect().left

    if (margin >= w + GAP * 2) {
      // Marge gauche, à hauteur du nom de qui répond (ou du début de la réponse)
      const label = answer?.querySelector(".message__persona") || anchor
      const top = label.getBoundingClientRect().top
      const lineHeight = Math.min(label.getBoundingClientRect().height, 28)
      return { x: column.left - w - GAP, y: clampY(top + lineHeight / 2 - h / 2) }
    }
    if (!answer) {
      // Conversation vide sur petit écran : au-dessus de l'accueil, centré
      const welcome = anchor.getBoundingClientRect()
      return { x: welcome.left + welcome.width / 2 - w / 2, y: clampY(welcome.top - h - 4) }
    }
    // Petit écran : logé devant le nom de qui répond (place réservée par is-companion-host)
    const rect = answer.getBoundingClientRect()
    if (rect.top >= box.top + 8) return { x: rect.left, y: clampY(rect.top), host: answer }
    // Le début de la réponse est passé au-dessus (réponse longue) : plutôt que de couvrir le texte en haut,
    // il se range en bas à gauche, sur la ligne du bouton « Suggestions » ; chat_scroll réserve cette bande
    // (classe is-docked) pour que la fin de la réponse reste au-dessus.
    // Le début de la réponse est passé au-dessus de la zone visible.
// Le compagnon se range en bas à gauche, au-dessus de la saisie.
// chat_scroll réserve cet espace pour éviter de masquer le texte.
      const x = column.left
      const y = box.bottom - h - 8

      return { x, y, host: answer, docked: true }
  }

  setHost(message) {
    if (this.host === message) return
    this.host?.classList.remove("is-companion-host")
    this.host = message
    this.host?.classList.add("is-companion-host")
  }

  // ---- États

  updateState() {
    const chat = document.querySelector(".chat-app, .explorer-chat")
    const busy = !!chat?.querySelector(".message__thinking, #message_form textarea[disabled]")
    if (this.wasBusy && !busy && chat) {
      if (this.lastAnswerEmpty(chat)) this.react("confused", false)
      else if (chat.dataset.whatIf === "true") this.react("surprise", false)
    }
    this.wasBusy = busy

    let state = "neutral"
    if (busy) state = "thinking"
    else if (this.reaction) state = this.reaction
    else if (this.sleeping) state = "sleepy"
    if (this.svgTarget.dataset.state !== state) this.svgTarget.dataset.state = state
  }

  // La dernière réponse dit qu'il n'y a pas d'éléments dans le texte
  lastAnswerEmpty(chat) {
    const answers = chat.querySelectorAll(".message--assistant")
    const last = answers[answers.length - 1]
    return !!(last && this.noAnswerValue && last.textContent.includes(this.noAnswerValue))
  }

  // Réaction passagère, puis retour à l'état de fond
  react(kind, refresh = true) {
    this.reaction = kind
    this.wake()
    clearTimeout(this.reactionTimer)
    this.reactionTimer = setTimeout(() => { this.reaction = null; this.updateState() }, REACTIONS[kind])
    if (refresh) this.updateState()
  }

  onActivity() {
    if (this.sleeping) { this.wake(); this.updateState(); return }
    const now = Date.now() // au plus un réarmement par seconde (pointermove est très fréquent)
    if (now - (this.lastActivity || 0) < 1000) return
    this.lastActivity = now
    this.armIdle()
  }

  wake() {
    this.sleeping = false
    this.armIdle()
  }

  armIdle() {
    clearTimeout(this.idleTimer)
    this.idleTimer = setTimeout(() => { this.sleeping = true; this.updateState() }, this.idleSecondsValue * 1000)
  }
}
