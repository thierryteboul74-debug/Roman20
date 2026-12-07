import { Controller } from "@hotwired/stimulus"

// « Le récit » (stories/show) : onglets sur le bord gauche de la zone d'information — Résumé, Lieux, Repères de temps.
// Chaque résumé affiché (stories/_panels) a ses trois panneaux ; l'onglet choisi est retenu dans le navigateur, pour
// rester le même quand le lecteur passe d'un chapitre à l'autre (le cadre est alors rendu de nouveau).
const TAB_KEY = "roman.storyTab"
const TABS = ["summary", "places", "time"]

export default class extends Controller {
  static targets = ["tab"]

  connect() {
    let tab = "summary"
    try { tab = localStorage.getItem(TAB_KEY) || tab } catch (_) { /* stockage indisponible */ }
    this.show(TABS.includes(tab) ? tab : "summary")
  }

  select({ currentTarget }) {
    this.show(currentTarget.dataset.tab)
    try { localStorage.setItem(TAB_KEY, currentTarget.dataset.tab) } catch (_) { /* stockage indisponible */ }
    this.element.closest("#entity_sheet")?.scrollTo({ top: 0 })
  }

  show(tab) {
    this.element.dataset.tab = tab
    this.tabTargets.forEach((button) => {
      const selected = button.dataset.tab === tab
      button.setAttribute("aria-selected", String(selected))
      button.tabIndex = selected ? 0 : -1
    })
    this.element.querySelectorAll(".story-panel").forEach((panel) => { panel.hidden = panel.dataset.panel !== tab })
  }

  // Flèches haut / bas entre les onglets (rôle tablist vertical)
  tabTargetConnected(button) {
    button.addEventListener("keydown", (event) => {
      if (!["ArrowUp", "ArrowDown"].includes(event.key)) return
      event.preventDefault()
      const index = this.tabTargets.indexOf(button) + (event.key === "ArrowDown" ? 1 : -1)
      const next = this.tabTargets[(index + this.tabTargets.length) % this.tabTargets.length]
      next.focus()
      next.click()
    })
  }
}
