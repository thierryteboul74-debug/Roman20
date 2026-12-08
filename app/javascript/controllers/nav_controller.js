import { Controller } from "@hotwired/stimulus"

// Barre latérale (connecté) :
// - ordinateur : réduction et redimensionnement mémorisés ;
// - téléphone : menu burger et tiroir latéral ;
// - historique des conversations : tiroir indépendant.

const KEY = "roman.navCollapsed"
const WIDTH_KEY = "roman.navWidth"
const MIN_WIDTH = 200
const MAX_WIDTH = 480
const DEFAULT_WIDTH = 240

export default class extends Controller {
  static targets = ["resize"]

  connect() {
    document.documentElement.classList.remove("history-open")
    document.documentElement.classList.remove("nav-mobile-open")

    this.burger = document.getElementById("nav-mobile-burger")
    this.backdrop = document.getElementById("nav-mobile-backdrop")

    this.mobileMedia = window.matchMedia("(max-width: 767px)")

    this.handleOpenMobile = this.openMobile.bind(this)
    this.handleCloseMobile = this.closeMobile.bind(this)
    this.handleKeydown = this.onKeydown.bind(this)
    this.handleScreenChange = this.onScreenChange.bind(this)
    this.handleBeforeCache = this.beforeCache.bind(this)

    this.burger?.addEventListener("click", this.handleOpenMobile)
    this.backdrop?.addEventListener("click", this.handleCloseMobile)

    document.addEventListener("keydown", this.handleKeydown)
    document.addEventListener("turbo:before-cache", this.handleBeforeCache)

    this.mobileMedia.addEventListener("change", this.handleScreenChange)

    this.burger?.setAttribute("aria-expanded", "false")

    this.updateLabel()
  }

  disconnect() {
    this.burger?.removeEventListener("click", this.handleOpenMobile)
    this.backdrop?.removeEventListener("click", this.handleCloseMobile)

    document.removeEventListener("keydown", this.handleKeydown)
    document.removeEventListener("turbo:before-cache", this.handleBeforeCache)

    this.mobileMedia?.removeEventListener("change", this.handleScreenChange)

    this.closeMobile(false)
  }

  // ---------- Menu mobile

  openMobile() {
    if (!this.mobileMedia.matches) return

    document.documentElement.classList.remove("history-open")
    document.documentElement.classList.add("nav-mobile-open")

    this.burger?.setAttribute("aria-expanded", "true")

    this.element.querySelector(".app-navbar__mobile-close")?.focus()
  }

  closeMobile(restoreFocus = true) {
    const wasOpen = document.documentElement.classList.contains("nav-mobile-open")

    document.documentElement.classList.remove("nav-mobile-open")

    this.burger?.setAttribute("aria-expanded", "false")

    if (wasOpen && restoreFocus !== false && this.mobileMedia?.matches) {
      this.burger?.focus()
    }
  }

  onKeydown(event) {
    if (event.key !== "Escape") return

    if (document.documentElement.classList.contains("history-open")) {
      this.closeHistory()
      return
    }

    if (document.documentElement.classList.contains("nav-mobile-open")) {
      this.closeMobile()
    }
  }

  onScreenChange() {
    this.closeMobile(false)
    this.closeHistory()
  }

  beforeCache() {
    this.closeMobile(false)
    this.closeHistory()
  }

  // ---------- Réduction de la colonne sur ordinateur

  toggle() {
    const collapsed = document.documentElement.classList.toggle("nav-collapsed")

    try {
      localStorage.setItem(KEY, collapsed ? "1" : "0")
    } catch (_) {
      /* stockage indisponible */
    }

    this.updateLabel()
  }

  // ---------- Largeur de la colonne

  startResize(event) {
    if (event.button !== 0) return

    event.preventDefault()

    const handle = event.currentTarget

    handle.setPointerCapture(event.pointerId)
    handle.classList.add("is-dragging")

    document.body.style.cursor = "col-resize"
    document.body.style.userSelect = "none"

    const left = this.element.getBoundingClientRect().left

    const move = (e) => this.setWidth(e.clientX - left, false)

    const stop = () => {
      handle.classList.remove("is-dragging")

      document.body.style.cursor = ""
      document.body.style.userSelect = ""

      handle.removeEventListener("pointermove", move)
      handle.removeEventListener("pointerup", stop)
      handle.removeEventListener("pointercancel", stop)

      this.saveWidth()
    }

    handle.addEventListener("pointermove", move)
    handle.addEventListener("pointerup", stop)
    handle.addEventListener("pointercancel", stop)
  }

  resizeKey(event) {
    const step = {
      ArrowLeft: -16,
      ArrowRight: 16
    }[event.key]

    if (!step) return

    event.preventDefault()

    this.setWidth(this.width + step)
  }

  resetWidth() {
    this.setWidth(DEFAULT_WIDTH)
  }

  get width() {
    return this.element.getBoundingClientRect().width
  }

  setWidth(px, save = true) {
    const width = Math.round(
      Math.min(MAX_WIDTH, Math.max(MIN_WIDTH, px))
    )

    document.documentElement.style.setProperty(
      "--sidebar-width",
      `${width}px`
    )

    this.resizeTarget.setAttribute("aria-valuenow", width)

    window.dispatchEvent(new Event("resize"))

    if (save) this.saveWidth()
  }

  saveWidth() {
    try {
      localStorage.setItem(
        WIDTH_KEY,
        String(Math.round(this.width))
      )
    } catch (_) {
      /* stockage indisponible */
    }
  }

  // ---------- Historique des conversations

  closeHistory() {
    document.documentElement.classList.remove("history-open")
  }

  // ---------- Accessibilité du bouton desktop

  updateLabel() {
    const button = this.element.querySelector(".app-navbar__collapse")

    if (!button) return

    const collapsed = document.documentElement.classList.contains("nav-collapsed")

    button.setAttribute(
      "aria-label",
      collapsed ? "Déplier la barre latérale" : "Replier la barre latérale"
    )

    button.setAttribute(
      "aria-expanded",
      collapsed ? "false" : "true"
    )
  }
}
