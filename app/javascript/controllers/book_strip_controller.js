import { Controller } from "@hotwired/stimulus"

// Roman 2.0 : choix des chapitres sur la frise du livre. Émet « book-strip:change » avec { from, to }, ou null
// pour le livre entier.
//  - clic : ce chapitre seul (re-clic : livre entier) ; Maj + clic : plage depuis le chapitre déjà choisi ;
//  - marque-page : un clic choisit « du début jusqu'à ce chapitre », ce que le lecteur a déjà lu ;
//  - téléphone : une liste et deux flèches (précédent, suivant) remplacent les barres, avec les mêmes effets ;
//  - « Résumé de l'histoire » : « Voir sur la carte » choisit un chapitre (ou le livre entier) depuis la fenêtre.
// Le marque-page est un paramètre lecteur/livre partagé avec le chat (anti-spoiler) : la frise s'ouvre sur le
// marque-page enregistré (saved) et un nouveau choix est enregistré (PATCH bookmarkUrl). L'activer ou le désactiver
// est aussi enregistré (PATCH active=0|1) : la frise se rouvre dans l'état choisi par le lecteur (active).
export default class extends Controller {
  static targets = ["bar", "bars", "clear", "bookmark", "help", "select", "prev", "next"]
  static values = { bookmarkUrl: String, saved: String, active: Boolean }

  connect() {
    this.resizeObserver = new ResizeObserver(() => this.updateOverflow())
    this.resizeObserver.observe(this.barsTarget)
    this.updateOverflow()
    this.chapters = null
    this.setBookmarkActive(false)
    const saved = this.savedPosition
    if (saved !== null && this.activeValue) {
      this.setBookmarkActive(true)
      this.change({ from: this.start, to: Math.max(saved, this.start) })
    }
    this.render()
    this.dispatch("ready")
  }

  disconnect() {
    this.resizeObserver?.disconnect()
  }

  updateOverflow() {
    const styles = getComputedStyle(this.barsTarget)
    const gap = parseFloat(styles.columnGap) || 0
    const contentSize = this.barTargets.reduce((total, bar) => total + (parseFloat(getComputedStyle(bar).flexBasis) || 0), 0) +
      Math.max(0, this.barTargets.length - 1) * gap
    const availableSize = this.barsTarget.clientWidth
    const scrollable = availableSize > 0 && contentSize > availableSize * 1.5
    this.barsTarget.classList.toggle("is-scrollable", scrollable)
    this.barsTarget.classList.toggle("is-fit", !scrollable)
    requestAnimationFrame(() => this.placePartLabels())
  }

  // Libellé d'une partie (« Partie 1 ») centré au-dessus de ses chapitres : du trait de la partie jusqu'au trait
  // suivant (ou la fin de la frise), sans en déborder
  placePartLabels() {
    const bars = this.barTargets
    bars.forEach((bar, index) => {
      const label = bar.querySelector(".book-strip__part-label")
      if (!label) return
      const start = bar.offsetLeft + bar.offsetWidth / 2
      const next = bars.slice(index + 1).find((other) => other.dataset.part === "true")
      const last = bars[bars.length - 1]
      const end = next ? next.offsetLeft + next.offsetWidth / 2 : last.offsetLeft + last.offsetWidth
      label.style.left = `${(start + end) / 2 - bar.offsetLeft}px`
      label.style.maxWidth = `${Math.max(0, end - start - 8)}px`
    })
  }

  // Barre de la frise, ou barre de présence d'une fiche d'entité
  // Marque-page : enregistré AVANT d'annoncer le changement (le résumé affiché s'arrête au marque-page enregistré)
  pick(event) {
    return this.apply(Number(event.currentTarget.dataset.position), event.currentTarget.dataset.part === "true", event.shiftKey)
  }

  // Téléphone : liste des chapitres (« Parcourir les chapitres » = valeur vide, tout le livre)
  choose({ currentTarget }) {
    if (currentTarget.value === "") return this.clear()
    return this.apply(Number(currentTarget.value), false, false)
  }

  // Téléphone : flèches. Précédent depuis le premier chapitre : tout le livre ; suivant depuis le dernier : rien
  step({ currentTarget }) {
    const positions = this.chapterPositions
    const scope = this.chapters
    const index = scope && scope.from === scope.to ? positions.indexOf(scope.to) : -1
    const next = index + Number(currentTarget.dataset.delta)
    if (!scope && Number(currentTarget.dataset.delta) < 0) return
    if (next < 0) return this.clear()
    if (next >= positions.length) return
    return this.apply(positions[next], false, false)
  }

  // « Voir sur la carte » dans la fenêtre « Résumé de l'histoire » (story-modal:map) : position vide = tout le livre
  showChapter({ detail: { position } }) {
    if (position === "") return this.clear()
    return this.apply(Number(position), false, false)
  }

  // Positions des vrais chapitres, dans l'ordre (sans les séparateurs de partie)
  get chapterPositions() {
    return this.barTargets.filter((bar) => bar.dataset.part !== "true").map((bar) => Number(bar.dataset.position))
  }

  // Choix d'un chapitre, quelle que soit la commande (barre, liste ou flèche)
  async apply(position, isPart, shiftKey) {
    const scope = this.chapters
    if (this.bookmarkActive) {
      if (isPart) return
      const to = Math.max(position, this.start)
      await this.save(to)
      this.change({ from: this.start, to })
    } else if (shiftKey && scope) {
      this.change({ from: Math.min(scope.from, position), to: Math.max(scope.to, position) })
    } else if (scope && scope.from === position && scope.to === position) {
      this.change(null)
    } else {
      this.change({ from: position, to: position })
    }
  }

  // Activer : le marque-page enregistré, sinon la sélection en cours (enregistrée). Désactiver : tout le livre.
  // « book-strip:bookmark » : la zone d'information passe en mode anti-spoiler (ou en sort)
  async toggleBookmark() {
    const active = !this.bookmarkActive
    this.setBookmarkActive(active)
    const saved = this.savedPosition
    if (active && saved !== null) {
      this.change({ from: this.start, to: Math.max(saved, this.start) })
    } else if (active && this.chapters) {
      const to = Math.max(this.chapters.to, this.start)
      await this.save(to)
      this.change({ from: this.start, to })
    } else {
      this.change(null)
    }
    this.remember(active)
    this.dispatch("bookmark")
  }

  get bookmarkActive() {
    return this.bookmarkTarget.getAttribute("aria-pressed") === "true"
  }

  setBookmarkActive(active) {
    this.bookmarkTarget.setAttribute("aria-pressed", String(active))
    this.bookmarkTarget.setAttribute("aria-label", `${active ? "Désactiver" : "Activer"} le marque-page`)
    this.bookmarkTarget.title = active ? "Afficher tout le livre" : "Ne montrer que ce que vous avez déjà lu"
  }

  get savedPosition() {
    return this.hasSavedValue && this.savedValue !== "" ? Number(this.savedValue) : null
  }

  async save(position) {
    if (!this.hasBookmarkUrlValue || this.savedPosition === position) return
    this.savedValue = String(position)
    const token = document.querySelector("meta[name='csrf-token']")?.content
    try {
      await fetch(this.bookmarkUrlValue, {
        method: "PATCH",
        headers: { "Content-Type": "application/json", Accept: "application/json", "X-CSRF-Token": token },
        body: JSON.stringify({ chapter: position })
      })
    } catch (error) {
      console.warn("Marque-page non enregistré", error)
    }
  }

  // Activé ou désactivé : enregistré pour le prochain chargement de la page (le chapitre enregistré est conservé)
  remember(active) {
    if (!this.hasBookmarkUrlValue || this.activeValue === active) return
    this.activeValue = active
    const token = document.querySelector("meta[name='csrf-token']")?.content
    fetch(this.bookmarkUrlValue, {
      method: "PATCH",
      headers: { "Content-Type": "application/json", Accept: "application/json", "X-CSRF-Token": token },
      body: JSON.stringify({ active: active ? "1" : "0" })
    }).catch((error) => console.warn("État du marque-page non enregistré", error))
  }

  // Le graphe vient de démarrer (« graph:ready ») : s'il a manqué le marque-page annoncé à l'ouverture (contrôleurs
  // connectés dans l'autre ordre), on le lui redonne
  announce() {
    if (this.chapters) this.dispatch("change", { detail: this.chapters })
  }

  clear() {
    if (this.bookmarkActive) this.remember(false)
    this.setBookmarkActive(false)
    this.change(null)
  }

  change(scope) {
    const same = JSON.stringify(scope) === JSON.stringify(this.chapters)
    this.chapters = scope
    this.render()
    if (!same) this.dispatch("change", { detail: scope })
  }

  // Carte du lecteur : un trait sous chaque chapitre, d'autant plus marqué qu'il a été exploré
  showCoverage({ detail: { map } }) {
    const coverage = new Map((map?.chapters || []).map((chapter) => [chapter.position, chapter.coverage]))
    this.barTargets.forEach((bar) => {
      if (bar.dataset.part === "true") return
      const part = coverage.get(Number(bar.dataset.position)) || 0
      bar.style.setProperty("--coverage", part === 0 ? 0 : Math.min(1, 0.2 + part * 2))
      bar.dataset.label ||= bar.title
      bar.title = map ? `${bar.dataset.label} · exploré à ${Math.round(100 * part)} %` : bar.dataset.label
    })
  }

  // Premier vrai chapitre : le préambule (table des matières) et les séparateurs de partie sont exclus
  get start() {
    const first = this.barTargets.find((bar) => bar.dataset.preamble !== "true" && bar.dataset.part !== "true") ||
                  this.barTargets[0]
    return Number(first.dataset.position)
  }

  // Liste et flèches du téléphone : même état que les barres
  renderPicker(scope) {
    if (!this.hasSelectTarget) return
    const single = scope && scope.from === scope.to
    this.selectTarget.value = single ? String(scope.to) : ""
    const positions = this.chapterPositions
    this.prevTarget.disabled = !scope
    this.nextTarget.disabled = single && positions.indexOf(scope.to) === positions.length - 1
  }

  render() {
    const scope = this.chapters
    const bookmark = this.bookmarkActive
    this.barTargets.forEach((bar) => {
      const position = Number(bar.dataset.position)
      const chosen = scope !== null && position >= scope.from && position <= scope.to
      bar.classList.toggle("is-chosen", chosen)
      bar.classList.toggle("is-faded", scope !== null && !chosen)
      bar.classList.toggle("is-bookmark", bookmark && scope !== null && position === scope.to)
      bar.setAttribute("aria-pressed", chosen)
    })
    if (scope) {
      this.barTargets.find((bar) => Number(bar.dataset.position) === scope.to)
        ?.scrollIntoView({ block: "nearest", inline: "nearest" })
    }
    this.clearTarget.disabled = !scope
    this.renderPicker(scope)
    // Consigne seulement pendant le choix du marque-page ; le reste est dans l'aide de la carte (icône ⓘ)
    this.helpTarget.textContent = bookmark ? "Cliquez sur le dernier chapitre que vous avez lu." : ""
  }
}
