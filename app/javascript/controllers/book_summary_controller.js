import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["content", "text", "button", "label", "icon"]

  connect() {
    this.expanded = false
    this.visibleLines = 6

    this.resizeObserver = new ResizeObserver(() => {
      this.refresh()
    })

    this.resizeObserver.observe(this.textTarget)

    this.refresh()
  }

  disconnect() {
    this.resizeObserver?.disconnect()
  }

  toggle() {
    this.expanded = !this.expanded
    this.refresh()
  }

  refresh() {
    const styles = window.getComputedStyle(this.textTarget)

    const lineHeight =
      parseFloat(styles.lineHeight) ||
      parseFloat(styles.fontSize) * 1.5

    const collapsedHeight = lineHeight * this.visibleLines
    const fullHeight = this.textTarget.scrollHeight

    const needsToggle = fullHeight > collapsedHeight + 1

    if (!needsToggle) {
      this.expanded = false
    }

    this.buttonTarget.hidden = !needsToggle

    this.contentTarget.style.maxHeight = `${
      this.expanded || !needsToggle
        ? fullHeight
        : collapsedHeight
    }px`

    this.labelTarget.textContent = this.expanded
      ? "Réduire"
      : "Lire la suite"

    this.iconTarget.classList.toggle(
      "is-expanded",
      this.expanded
    )

    this.buttonTarget.setAttribute(
      "aria-expanded",
      String(this.expanded)
    )
  }
}
