import { Controller } from "@hotwired/stimulus"

// Roman 2.0 : dessin et navigation du graphe d'un livre (SVG, disposition calculée par d3-force).
//  - vue initiale : entités les plus mentionnées, liens les plus sûrs entre elles (API JSON) ;
//  - clic : fiche de l'entité, rendue par Rails dans le turbo-frame « entity_sheet » ;
//  - « Développer » ou double-clic : ajoute les voisins contenus dans la fiche (data-neighbours) ;
//  - types, nombre d'entités et chapitres (book_strip_controller.js) : le graphe est rechargé ;
//  - carte du lecteur (exploration_controller.js) : entités visitées, à découvrir, liens parcourus, fil d'Ariane ;
//  - nombre de relations et confiance : filtrés ici, sans appel au serveur.
const SVG = "http://www.w3.org/2000/svg"
const DOUBLE_CLICK_MS = 350
const DRAG_THRESHOLD = 4 // px : en dessous, un appui est un clic
const RELOAD_MS = 350     // attente après le dernier réglage avant de recharger
const MAX_EDGES = 400     // relations demandées au serveur, filtrées ensuite ici
const TRAIL_LENGTH = 12   // dernières fiches ouvertes reliées sur la carte
const FRONTIER_ADDED = 15 // entités « à découvrir » ajoutées avec le parcours
const MIN_ZOOM = 0.15
const DENSE = 80         // au-delà, seuls les noms des grandes entités sont affichés

const radius = (node) => 6 + Math.sqrt(node.mentions || 1) * 1.1
const clamp = (value, min, max) => Math.min(max, Math.max(min, value))
const plural = (count, word) => `${count} ${word}${count > 1 ? "s" : ""}`

function svg(name, attributes = {}, parent = null) {
  const element = document.createElementNS(SVG, name)
  Object.entries(attributes).forEach(([key, value]) => element.setAttribute(key, value))
  parent?.append(element)
  return element
}

export default class extends Controller {
  static targets = ["svg", "world", "edges", "nodes", "status", "sheet", "hint", "entity", "focus", "trail",
                    "type", "typeCount", "range"]
  static values = {
    dataUrl: String, entityUrl: String, factUrl: String,
    types: { type: String, default: "character,location" },
    nodeCount: { type: Number, default: 20 },
    edgeCount: { type: Number, default: 40 },
    minConfidence: { type: Number, default: 60 },
    expandLimit: { type: Number, default: 6 },
    focus: Object // entités et relations d'une réponse du chat, mises en évidence
  }

  // Avant connect : Stimulus peut signaler une fiche déjà présente (page restaurée par Turbo)
  initialize() {
    this.nodes = new Map()
    this.links = new Map()
    this.pairs = []
    this.selected = null
    this.chapters = null // chapitres choisis : { from, to }, ou null pour le livre entier
    this.map = null      // carte du lecteur, ou null si elle est masquée ou vide
    this.trail = []
  }

  async connect() {
    this.view = { x: 0, y: 0, k: 1 }
    this.chapters = null
    this.showFilters()
    this.clear()
    this.resizeObserver = new ResizeObserver(() => this.resize())
    this.resizeObserver.observe(this.svgTarget)
    this.dispatch("ready")
    this.d3 = await import("d3-force") // chargé seulement sur cette page
    if (this.element.isConnected) this.load()
  }

  disconnect() {
    this.simulation?.stop()
    this.request?.abort()
    clearTimeout(this.reloadTimer)
    clearTimeout(this.sheetTimer)
    this.resizeObserver?.disconnect()
  }

  // ---------- Données ----------

  clear() {
    this.simulation?.stop()
    this.nodes = new Map() // id -> { id, name, type, mentions, x, y, element }
    this.links = new Map() // id de relation -> { id, source, target, label, confidence, pinned }
    this.pairs = []        // un trait par paire d'entités reliées
    this.selected = null
    this.autoFit = true    // cadrage automatique tant que le lecteur n'a pas bougé la vue
    this.nodesTarget.replaceChildren()
    this.edgesTarget.replaceChildren()
  }

  async load() {
    this.request?.abort()
    this.request = new AbortController()
    const query = new URLSearchParams({ types: this.typesValue, nodes: this.nodeCountValue,
                                        edges: MAX_EDGES, min_confidence: 0, ...this.chapterParams })
    try {
      const response = await fetch(`${this.dataUrlValue}?${query}`,
                                   { headers: { Accept: "application/json" }, signal: this.request.signal })
      if (response.status === 401) return window.location.reload() // session expirée : page de connexion
      if (!response.ok) throw new Error(`HTTP ${response.status}`)
      this.replace(await response.json())
    } catch (error) {
      if (error.name !== "AbortError") this.statusTarget.textContent = "Le graphe n'a pas pu être chargé. Rechargez la page."
    }
  }

  get chapterParams() {
    return this.chapters ? { chapter_from: this.chapters.from, chapter_to: this.chapters.to } : {}
  }

  // Nouvelle vue envoyée par le serveur ; une entité déjà affichée garde sa place.
  replace(data) {
    const previous = this.nodes
    this.nodes = new Map()
    this.links = new Map(data.edges.map((edge) => [edge.id, edge]))
    this.nodesTarget.replaceChildren()
    const focus = this.hasFocusValue ? this.focusValue : { nodes: [], edges: [] }
    const nodes = new Map([...focus.nodes, ...data.nodes].map((node) => [node.id, node]))
    nodes.forEach((node, id) => {
      const { x = this.jitter(), y = this.jitter(), fx, fy } = previous.get(id) || {}
      this.nodes.set(id, { ...node, x, y, fx, fy })
    })
    focus.edges.forEach((edge) => this.links.set(edge.id, edge))
    this.typeCountTargets.forEach((count) => { count.textContent = data.types[count.dataset.type] || 0 })
    this.autoFit = true
    this.draw()
    this.showCounts()
    if (this.selected !== null) this.nodes.has(this.selected) ? this.select(this.selected) : this.close()
  }

  jitter() {
    return (Math.random() - 0.5) * 60
  }

  // Relations affichées : assez sûres, dans la limite choisie. Celles ajoutées par « Développer » (pinned) ne
  // comptent pas dans la limite ; celles de la réponse mise en évidence sont toujours là.
  visibleLinks() {
    const shown = [...this.links.values()].filter((link) => this.nodes.has(link.source) && this.nodes.has(link.target))
    const sure = shown.filter((link) => link.confidence >= this.minConfidenceValue)
    const best = sure.filter((link) => !link.pinned).sort((a, b) => b.confidence - a.confidence).slice(0, this.edgeCountValue)
    return new Set([...best, ...sure.filter((link) => link.pinned), ...shown.filter((link) => this.isFocusLink(link.id))])
  }

  // Ajoute entités et relations ; ce qui est déjà affiché garde sa position. Retourne le nombre d'ajouts visibles.
  merge({ nodes, edges }, aroundId = null) {
    const before = this.visibleLinks().size
    const anchor = this.nodes.get(aroundId) || { x: 0, y: 0 }
    const added = nodes.filter((node) => !this.nodes.has(node.id))
    added.forEach((node) => {
      this.nodes.set(node.id, { ...node, x: anchor.x + this.jitter(), y: anchor.y + this.jitter() })
    })
    edges.forEach((edge) => this.links.set(edge.id, { ...edge, pinned: true }))
    const linked = Math.max(0, this.visibleLinks().size - before)
    if (added.length || linked) this.draw()
    return { nodes: added.length, links: linked }
  }

  // ---------- Dessin ----------

  // Crée les éléments SVG manquants, retire les autres, puis relance la disposition.
  draw({ alpha = 0.9 } = {}) {
    this.nodes.forEach((node) => { node.element ||= this.buildNode(node) })
    this.svgTarget.classList.toggle("is-dense", this.nodes.size > DENSE)

    const pairs = new Map()
    this.visibleLinks().forEach((link) => {
      const source = this.nodes.get(link.source)
      const target = this.nodes.get(link.target)
      if (source === target) return
      const key = [source.id, target.id].sort((a, b) => a - b).join("-")
      if (!pairs.has(key)) pairs.set(key, { source, target, labels: new Set(), ids: [], best: link, focus: false })
      pairs.get(key).labels.add(link.label)
      pairs.get(key).ids.push(link.id)
      if (link.confidence > pairs.get(key).best.confidence) pairs.get(key).best = link
      pairs.get(key).focus ||= this.isFocusLink(link.id)
    })
    this.pairs = [...pairs.values()]
    this.edgesTarget.replaceChildren()
    this.pairs.forEach((pair) => this.buildEdge(pair))
    this.highlight()
    this.simulate(alpha)
  }

  buildNode(node) {
    const size = radius(node)
    const group = svg("g", { class: `graph-node graph-node--${node.type}`, tabindex: 0, role: "button",
                             "aria-label": node.name, "data-id": node.id }, this.nodesTarget)
    group.classList.toggle("is-large", size > 14)
    svg("circle", { class: "graph-node__ring", r: size + 5 }, group)
    svg("circle", { class: "graph-node__dot", r: size }, group)
    svg("text", { y: size + 13, "text-anchor": "middle" }, group).textContent = node.name
    svg("text", { class: "graph-node__step", x: -size - 3, y: -size + 2, "text-anchor": "end" }, group)
    const pin = svg("g", { class: "graph-node__pin", transform: `translate(${size * 0.8},${-size * 0.8})` }, group)
    svg("circle", { r: 8 }, pin)
    svg("text", { y: 4, "text-anchor": "middle" }, pin).textContent = "?"
    return group
  }

  // Le trait invisible facilite le survol.
  buildEdge(pair) {
    const group = svg("g", { class: "graph-edge", "data-relation-id": pair.best.id }, this.edgesTarget)
    pair.element = group
    pair.lines = [svg("line", {}, group),
                  svg("line", { class: "graph-edge__hit" }, group)]
    pair.text = svg("text", { "text-anchor": "middle" }, group)
    pair.text.textContent = [...pair.labels].join(" · ")
  }

  simulate(alpha) {
    const { forceSimulation, forceLink, forceManyBody, forceCollide, forceX, forceY } = this.d3
    this.simulation?.stop()
    const links = this.pairs.map(({ source, target }) => ({ source, target }))
    this.simulation = forceSimulation([...this.nodes.values()])
      .force("link", forceLink(links).distance(140).strength(0.25))
      .force("charge", forceManyBody().strength(-320))
      // Rappel doux vers le centre : les entités sans lien ne s'éloignent pas hors de l'écran
      .force("x", forceX(0).strength(0.07))
      .force("y", forceY(0).strength(0.07))
      .force("collide", forceCollide((node) => radius(node) + 22))
      .alpha(alpha)
      .alphaDecay(0.045)
      .on("tick", () => this.tick())

    // Animations réduites : disposition calculée d'un coup
    if (window.matchMedia("(prefers-reduced-motion: reduce)").matches) {
      this.simulation.stop().tick(150)
      this.tick()
    }
  }

  tick() {
    this.nodes.forEach((node) => node.element.setAttribute("transform", `translate(${node.x},${node.y})`))
    this.pairs.forEach(({ source, target, lines, text }) => {
      lines.forEach((line) => {
        line.setAttribute("x1", source.x)
        line.setAttribute("y1", source.y)
        line.setAttribute("x2", target.x)
        line.setAttribute("y2", target.y)
      })
      text.setAttribute("x", (source.x + target.x) / 2)
      text.setAttribute("y", (source.y + target.y) / 2)
    })
    this.trailTarget.setAttribute("points", this.trail.map((node) => `${node.x},${node.y}`).join(" "))
    if (this.autoFit && this.simulation.alpha() < 0.25) this.frameAll()
  }

  // Entité choisie : ses liens ressortent, les autres s'estompent.
  highlight() {
    const focused = new Set(this.hasFocusValue ? this.focusValue.nodes.map((node) => node.id) : [])
    this.nodes.forEach((node) => {
      node.element.classList.toggle("is-selected", node.id === this.selected)
      node.element.classList.toggle("is-focus", focused.has(node.id))
    })
    this.pairs.forEach(({ source, target, element, focus }) => {
      element.classList.toggle("is-focus", focus)
      const near = source.id === this.selected || target.id === this.selected
      element.classList.toggle("is-near", near)
      element.classList.toggle("is-dim", this.selected !== null && !near)
    })
    this.paintMap()
  }

  // ---------- Carte du lecteur ----------

  showMap({ detail: { map } }) {
    this.map = map && map.visited.length > 0 ? map : null // rien à montrer tant que rien n'est exploré
    this.paintMap()
  }

  paintMap() {
    const visited = new Map((this.map?.visited || []).map((entity) => [entity.id, entity]))
    const frontier = new Set((this.map?.frontier || []).map((entity) => entity.id))
    const passes = new Map((this.map?.traversed || []).map((link) => [link.id, link.count]))
    const steps = (this.map?.trail || []).slice(-TRAIL_LENGTH).filter((step) => this.nodes.has(step.id))

    this.nodes.forEach(({ id, element }) => {
      if (!element) return
      element.classList.toggle("is-visited", visited.has(id))
      element.classList.toggle("is-frontier", frontier.has(id))
      element.classList.toggle("is-unseen", this.map !== null && !visited.has(id))
      element.classList.toggle("is-asked", visited.get(id)?.questions > 0)
      element.querySelector(".graph-node__step").textContent =
        steps.filter((step) => step.id === id).map((step) => step.step).slice(-2).join(", ")
    })
    // Trait fin, un peu plus épais s'il y a plusieurs relations, ou à chaque passage du lecteur
    this.pairs.forEach(({ ids, element, lines }) => {
      const count = Math.max(0, ...ids.map((id) => passes.get(id) || 0))
      element.classList.toggle("is-trod", count > 0)
      element.classList.toggle("is-unseen", this.map !== null && count === 0)
      lines[0].setAttribute("stroke-width", count > 0 ? Math.min(4, 1.8 + 0.6 * count) : Math.min(2.2, 0.45 + 0.35 * ids.length))
    })
    this.trail = steps.length > 1 ? steps.map((step) => this.nodes.get(step.id)) : []
    this.trailTarget.setAttribute("points", this.trail.map((node) => `${node.x},${node.y}`).join(" "))
  }

  // Ajoute au graphe les entités visitées et les plus proches à découvrir (types cochés seulement)
  revealMap() {
    if (!this.map || !this.d3) return
    const types = this.typesValue.split(",")
    const nodes = [...this.map.visited, ...this.map.frontier.slice(0, FRONTIER_ADDED)].filter((node) => types.includes(node.type))
    this.autoFit = true
    const added = this.merge({ nodes, edges: this.map.traversed })
    this.showCounts(added.nodes || added.links
      ? `+${plural(added.nodes, "entité")}, +${plural(added.links, "relation")} — `
      : "Votre parcours est déjà affiché — ")
  }

  showCounts(prefix = "") {
    const counts = `${prefix}${plural(this.nodes.size, "entité")} · ${plural(this.pairs.length, "lien")}`
    this.statusTarget.textContent = this.nodes.size === 0 ? "Aucune entité à afficher avec ces filtres."
      : this.pairs.length === 0 ? `${counts} : cochez « Personnages » ou baissez la confiance minimale`
      : counts
  }

  // ---------- Filtres ----------

  // Cases et curseurs à l'image des réglages (la page peut avoir été restaurée par Turbo)
  showFilters() {
    const types = this.typesValue.split(",")
    this.typeTargets.forEach((box) => { box.checked = types.includes(box.value) })
    this.rangeTargets.forEach((range) => {
      range.value = this[`${range.name}Value`]
      this.showRange(range)
    })
  }

  showRange(range) {
    range.closest("label").querySelector("output").textContent = range.value
  }

  filterTypes(event) {
    const types = this.typeTargets.filter((box) => box.checked).map((box) => box.value)
    if (types.length === 0) { // au moins un type
      event.target.checked = true
      return
    }
    this.typesValue = types.join(",")
    this.reloadSoon()
  }

  filterRange({ target: range }) {
    this[`${range.name}Value`] = Number(range.value)
    this.showRange(range)
    if (range.name === "nodeCount") return this.reloadSoon()
    if (range.name !== "expandLimit" && this.d3) {
      this.draw({ alpha: 0.3 })
      this.showCounts()
    }
    if (range.name !== "edgeCount") this.refreshSheetSoon()
  }

  changeChapters({ detail }) {
    this.chapters = detail
    this.reloadSoon()
  }

  reloadSoon() {
    clearTimeout(this.reloadTimer)
    this.reloadTimer = setTimeout(() => { if (this.d3) this.load() }, RELOAD_MS)
  }

  // Les liens de la fiche dépendent de la confiance et du nombre de voisins
  refreshSheetSoon() {
    clearTimeout(this.sheetTimer)
    this.sheetTimer = setTimeout(() => { if (this.selected !== null) this.select(this.selected) }, RELOAD_MS)
  }

  // ---------- Réponse du chat mise en évidence ----------

  isFocusLink(id) {
    return this.hasFocusValue && this.focusValue.edges.some((edge) => edge.id === id)
  }

  clearFocus() {
    this.element.removeAttribute("data-graph-focus-value")
    this.focusTarget.remove()
    window.history.replaceState(window.history.state, "", window.location.pathname)
    this.load()
  }

  // ---------- Fiche de l'entité ----------

  // Geste du lecteur : enregistré dans son parcours (un double-clic l'est par expand)
  open(id, { expand = false } = {}) {
    if (!expand) this.dispatch("opened", { detail: { id } })
    this.select(id, { expand })
  }

  select(id, { expand = false } = {}) {
    this.selected = id
    this.expandWhenLoaded = expand
    this.highlight()
    const query = new URLSearchParams({ types: this.typesValue, min_confidence: this.minConfidenceValue,
                                        limit: this.expandLimitValue, ...this.chapterParams })
    this.sheetTarget.src = `${this.entityUrlValue.replace("ENTITY_ID", id)}?${query}`
  }

  // La fiche vient d'arriver dans le turbo-frame
  entityTargetConnected(sheet) {
    if (this.selected === null) return this.close() // fermée entre-temps
    this.hintTarget.hidden = true
    this.sheetTarget.parentElement.scrollTop = 0
    if (!this.expandWhenLoaded || Number(sheet.dataset.entityId) !== this.selected) return
    this.expandWhenLoaded = false
    this.expand()
  }

  expand() {
    const id = Number(this.entityTarget.dataset.entityId)
    this.dispatch("expanded", { detail: { id } })
    const added = this.merge(JSON.parse(this.entityTarget.dataset.neighbours), id)
    this.showCounts(added.nodes || added.links
      ? `+${plural(added.nodes, "entité")}, +${plural(added.links, "relation")} — `
      : "Ses meilleurs voisins sont déjà affichés — ")
  }

  hide() {
    const node = this.nodes.get(Number(this.entityTarget.dataset.entityId))
    if (node) {
      node.element.remove()
      this.nodes.delete(node.id)
      // Ses liens sont oubliés : « Développer » un voisin pourra les rajouter
      this.links.forEach((link) => { if ([link.source, link.target].includes(node.id)) this.links.delete(link.id) })
    }
    this.close()
    this.draw()
    this.showCounts()
  }

  // Citation qui prouve un lien, dans le tiroir des sources
  openLink(id) {
    this.dispatch("linked", { detail: { id } })
    document.getElementById("source_drawer").src = this.factUrlValue.replace("RELATION_ID", id)
  }

  close() {
    this.selected = null
    this.expandWhenLoaded = false
    this.sheetTarget.removeAttribute("src")
    this.sheetTarget.replaceChildren()
    this.hintTarget.hidden = false
    this.highlight()
  }

  // Réponse sans la fiche attendue (session expirée, graphe retiré) : on affiche la page reçue
  leave(event) {
    event.preventDefault()
    event.detail.visit(event.detail.response)
  }

  reset() {
    this.close()
    this.clear()
    this.load()
  }

  // ---------- Navigation : souris, doigt, clavier ----------

  nodeAt(event) {
    const element = event.target.closest(".graph-node")
    return element && this.nodes.get(Number(element.dataset.id))
  }

  grab(event) {
    if (event.button !== 0) return
    this.svgTarget.setPointerCapture(event.pointerId)
    this.pointer = { node: this.nodeAt(event), relationId: event.target.closest(".graph-edge")?.dataset.relationId, startX: event.clientX, startY: event.clientY,
                     viewX: this.view.x, viewY: this.view.y, moved: false }
  }

  drag(event) {
    const pointer = this.pointer
    if (!pointer) return
    const dx = event.clientX - pointer.startX
    const dy = event.clientY - pointer.startY
    if (!pointer.moved && Math.hypot(dx, dy) < DRAG_THRESHOLD) return
    pointer.moved = true
    this.autoFit = false
    if (pointer.node) {
      const point = this.toWorld(event)
      pointer.node.fx = point.x
      pointer.node.fy = point.y
      this.simulation.alphaTarget(0.2).restart()
    } else {
      this.view.x = pointer.viewX + dx
      this.view.y = pointer.viewY + dy
      this.applyView()
    }
  }

  release(event) {
    const pointer = this.pointer
    this.pointer = null
    if (!pointer) return
    if (pointer.moved) {
      this.simulation?.alphaTarget(0)
    } else if (event.type !== "pointerup") {
      return // geste interrompu par le navigateur
    } else if (pointer.relationId) {
      this.openLink(Number(pointer.relationId))
    } else if (pointer.node) {
      const again = this.lastClick?.id === pointer.node.id && event.timeStamp - this.lastClick.at < DOUBLE_CLICK_MS
      this.lastClick = again ? null : { id: pointer.node.id, at: event.timeStamp }
      this.open(pointer.node.id, { expand: again })
    }
  }

  key(event) {
    const node = this.nodeAt(event)
    if (!node || !["Enter", " "].includes(event.key)) return
    event.preventDefault()
    this.open(node.id)
  }

  wheel(event) {
    event.preventDefault()
    const box = this.svgTarget.getBoundingClientRect()
    this.zoomBy(event.deltaY < 0 ? 1.1 : 1 / 1.1,
                event.clientX - box.left - box.width / 2, event.clientY - box.top - box.height / 2)
  }

  zoomIn() { this.zoomBy(1.25) }
  zoomOut() { this.zoomBy(1 / 1.25) }

  // Zoom autour d'un point (coordonnées écran, depuis le centre du graphe) : ce point reste immobile.
  zoomBy(factor, x = 0, y = 0) {
    const k = clamp(this.view.k * factor, MIN_ZOOM, 3)
    const ratio = k / this.view.k
    this.autoFit = false
    this.view = { k, x: x - (x - this.view.x) * ratio, y: y - (y - this.view.y) * ratio }
    this.applyView()
  }

  fit() {
    this.autoFit = true
    this.frameAll()
  }

  // Fenêtre redimensionnée ou filtres ouverts
  resize() {
    this.autoFit && this.nodes.size > 0 ? this.frameAll() : this.applyView()
  }

  frameAll() {
    const nodes = [...this.nodes.values()]
    if (nodes.length === 0) return
    const xs = nodes.map((node) => node.x)
    const ys = nodes.map((node) => node.y)
    const [left, right, top, bottom] = [Math.min(...xs), Math.max(...xs), Math.min(...ys), Math.max(...ys)]
    const k = clamp(Math.min(this.svgTarget.clientWidth / (right - left + 160),
                             this.svgTarget.clientHeight / (bottom - top + 120)), MIN_ZOOM, 1.6)
    this.view = { k, x: -((left + right) / 2) * k, y: -((top + bottom) / 2) * k }
    this.applyView()
  }

  toWorld(event) {
    const box = this.svgTarget.getBoundingClientRect()
    return { x: (event.clientX - box.left - box.width / 2 - this.view.x) / this.view.k,
             y: (event.clientY - box.top - box.height / 2 - this.view.y) / this.view.k }
  }

  applyView() {
    const { x, y, k } = this.view
    this.worldTarget.setAttribute("transform", `translate(${this.svgTarget.clientWidth / 2 + x},${this.svgTarget.clientHeight / 2 + y}) scale(${k})`)
    // Les noms gardent une taille lisible quel que soit le zoom
    this.svgTarget.style.setProperty("--graph-label", `${Math.min(22, 12 / k)}px`)
    this.svgTarget.classList.toggle("is-zoomed", k > 1.4)
  }
}
