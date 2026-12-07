import { Controller } from "@hotwired/stimulus"

// Roman 2.0 : « Mon exploration », sous-menu de la barre latérale de l'Explorer (explorations/_sidebar).
// Enregistre les gestes du lecteur sur la carte (par lots, pour ne jamais ralentir la page), puis recharge le panneau
// rendu par Rails. Le panneau contient la carte (data-map), transmise au graphe et à la frise par l'événement
// « exploration:map » : { map }, ou { map: null } si le lecteur l'a masquée. La carte étant hors de la barre latérale,
// tout passe par des événements de fenêtre (gestes : graph:*, chapitres : book-strip:change, ajout : exploration:reveal).
const FLUSH_MS = 3000
const MAX_BATCH = 20
const MAX_QUEUE = 100 // limite d'un envoi côté serveur
const SHOWN_KEY = "roman.explorationShown" // interrupteur « Mon parcours sur la carte », éteint par défaut

export default class extends Controller {
  static targets = ["frame", "map"]
  static values = { url: String }

  initialize() {
    this.queue = []
    try { this.shown = localStorage.getItem(SHOWN_KEY) === "1" } catch (_) { this.shown = false }
  }

  connect() {
    this.onHide = () => { if (document.visibilityState === "hidden") this.flush() }
    document.addEventListener("visibilitychange", this.onHide)
    // Page restaurée par Turbo : la carte a pu changer depuis (question posée)
    if (this.frameTarget.hasAttribute("complete")) this.frameTarget.reload()
  }

  // Bouton « Précédent » : le navigateur peut rendre la page telle quelle, sans reconnecter les contrôleurs
  restored(event) {
    if (event.persisted) this.frameTarget.reload()
  }

  // Question résolue dans le chat de l'Explorer : elle rejoint « Mes questions » et le parcours
  refresh() {
    this.frameTarget.reload()
  }

  disconnect() {
    document.removeEventListener("visibilitychange", this.onHide)
    this.flush()
  }

  // ---------- Carte ----------

  mapTargetConnected() {
    this.share()
  }

  // Interrupteur « Mon parcours » de la carte (graph:trail, choix déjà retenu par graph_controller.js).
  // Allumé : le parcours est marqué sur la carte, et ses entités et liens y sont ajoutés ; éteint : carte nue
  toggle({ detail: { shown } }) {
    this.shown = shown
    this.share()
    if (this.shown) this.reveal()
  }

  // Aussi appelé quand le graphe ou la frise sont prêts après la carte
  share() {
    if (!this.hasMapTarget) return
    this.dispatch("map", { detail: { map: this.shown ? JSON.parse(this.mapTarget.dataset.map) : null } })
  }

  // ---------- Gestes ----------

  opened({ detail }) { this.track({ kind: "entity_opened", entity_id: detail.id }) }
  expanded({ detail }) { this.track({ kind: "entity_expanded", entity_id: detail.id }) }
  linked({ detail }) { this.track({ kind: "relation_opened", relation_id: detail.id }) }

  chapters({ detail }) {
    if (detail) this.track({ kind: "chapters_viewed", chapter_from: detail.from, chapter_to: detail.to })
  }

  quote({ detail }) {
    this.track({ kind: "relation_opened", relation_id: detail.relationId })
    this.track({ kind: "passage_opened", chunk_id: detail.chunkId })
  }

  // Ajoute à la carte les entités et liens du parcours (graph_controller.js#revealMap)
  reveal() {
    this.dispatch("reveal")
  }

  track(event) {
    this.queue.push(event)
    if (this.queue.length >= MAX_BATCH) this.flush()
    else this.timer ||= setTimeout(() => this.flush(), FLUSH_MS)
  }

  async flush() {
    clearTimeout(this.timer)
    this.timer = null
    if (this.queue.length === 0) return
    const events = this.queue
    this.queue = []
    try {
      const response = await fetch(this.urlValue, {
        method: "POST", keepalive: true, body: JSON.stringify({ events }),
        headers: { Accept: "application/json", "Content-Type": "application/json" }
      })
      if (!response.ok) throw new Error(`HTTP ${response.status}`)
      if (this.element.isConnected) this.frameTarget.reload()
    } catch {
      this.queue = [...events, ...this.queue].slice(-MAX_QUEUE) // nouvel essai au prochain geste
    }
  }
}
