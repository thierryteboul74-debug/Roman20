import { Controller } from "@hotwired/stimulus"

// Roman 2.0 : dessin et navigation du graphe d'un livre (SVG, disposition calculée par d3-force).
//  - vue initiale : entités les plus mentionnées, liens les plus sûrs entre elles (API JSON) ;
//  - clic : fiche de l'entité, rendue par Rails dans le turbo-frame « entity_sheet » ;
//  - « Développer » ou double-clic : ajoute les voisins contenus dans la fiche (data-neighbours).
const SVG = "http://www.w3.org/2000/svg"
const DOUBLE_CLICK_MS = 350
const DRAG_THRESHOLD = 4 // px : en dessous, un appui est un clic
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
  static targets = ["svg", "world", "edges", "nodes", "status", "sheet", "hint", "entity"]
  static values = {
    dataUrl: String, entityUrl: String,
    types: { type: String, default: "character,location" },
    nodeCount: { type: Number, default: 20 },
    edgeCount: { type: Number, default: 40 },
    minConfidence: { type: Number, default: 60 },
    expandLimit: { type: Number, default: 6 }
  }

  // Avant connect : Stimulus peut signaler une fiche déjà présente (page restaurée par Turbo)
  initialize() {
    this.nodes = new Map()
    this.links = new Map()
    this.pairs = []
    this.selected = null
  }

  async connect() {
    this.view = { x: 0, y: 0, k: 1 }
    this.clear()
    this.resizeObserver = new ResizeObserver(() => this.applyView())
    this.resizeObserver.observe(this.svgTarget)
    this.d3 = await import("d3-force") // chargé seulement sur cette page
    if (this.element.isConnected) this.load()
  }

  disconnect() {
    this.simulation?.stop()
    this.request?.abort()
    this.resizeObserver?.disconnect()
  }

  // ---------- Données ----------

  clear() {
    this.simulation?.stop()
    this.nodes = new Map() // id -> { id, name, type, mentions, x, y, element }
    this.links = new Map() // id de relation -> { id, source, target, label, confidence }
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
                                        edges: this.edgeCountValue, min_confidence: this.minConfidenceValue })
    try {
      const response = await fetch(`${this.dataUrlValue}?${query}`,
                                   { headers: { Accept: "application/json" }, signal: this.request.signal })
      if (response.status === 401) return window.location.reload() // session expirée : page de connexion
      if (!response.ok) throw new Error(`HTTP ${response.status}`)
      this.merge(await response.json())
      this.showCounts()
    } catch (error) {
      if (error.name !== "AbortError") this.statusTarget.textContent = "Le graphe n'a pas pu être chargé. Rechargez la page."
    }
  }

  // Ajoute entités et liens ; ce qui est déjà affiché garde sa position. Retourne le nombre d'ajouts.
  merge({ nodes, edges }, aroundId = null) {
    const anchor = this.nodes.get(aroundId) || { x: 0, y: 0 }
    const added = nodes.filter((node) => !this.nodes.has(node.id))
    added.forEach((node) => {
      const jitter = () => (Math.random() - 0.5) * 60
      this.nodes.set(node.id, { ...node, x: anchor.x + jitter(), y: anchor.y + jitter() })
    })
    const linked = edges.filter((edge) => !this.links.has(edge.id))
    linked.forEach((edge) => this.links.set(edge.id, edge))
    if (added.length || linked.length) this.draw()
    return { nodes: added.length, links: linked.length }
  }

  // ---------- Dessin ----------

  // Crée les éléments SVG manquants, retire les autres, puis relance la disposition.
  draw() {
    this.nodes.forEach((node) => { node.element ||= this.buildNode(node) })
    this.svgTarget.classList.toggle("is-dense", this.nodes.size > DENSE)

    const pairs = new Map()
    this.links.forEach((link) => {
      const source = this.nodes.get(link.source)
      const target = this.nodes.get(link.target)
      if (!source || !target || source === target) return
      const key = [source.id, target.id].sort((a, b) => a - b).join("-")
      if (!pairs.has(key)) pairs.set(key, { source, target, labels: new Set(), count: 0 })
      pairs.get(key).labels.add(link.label)
      pairs.get(key).count += 1
    })
    this.pairs = [...pairs.values()]
    this.edgesTarget.replaceChildren()
    this.pairs.forEach((pair) => this.buildEdge(pair))
    this.highlight()
    this.simulate()
  }

  buildNode(node) {
    const size = radius(node)
    const group = svg("g", { class: `graph-node graph-node--${node.type}`, tabindex: 0, role: "button",
                             "aria-label": node.name, "data-id": node.id }, this.nodesTarget)
    group.classList.toggle("is-large", size > 14)
    svg("circle", { r: size }, group)
    svg("text", { y: size + 13, "text-anchor": "middle" }, group).textContent = node.name
    return group
  }

  // Trait fin, un peu plus épais s'il y a plusieurs relations ; le trait invisible facilite le survol.
  buildEdge(pair) {
    const group = svg("g", { class: "graph-edge" }, this.edgesTarget)
    pair.element = group
    pair.lines = [svg("line", { "stroke-width": Math.min(2.2, 0.8 + 0.35 * (pair.count - 1)) }, group),
                  svg("line", { class: "graph-edge__hit" }, group)]
    pair.text = svg("text", { "text-anchor": "middle" }, group)
    pair.text.textContent = [...pair.labels].join(" · ")
  }

  simulate() {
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
      .alpha(0.9)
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
    if (this.autoFit && this.simulation.alpha() < 0.25) this.frameAll()
  }

  // Entité choisie : ses liens ressortent, les autres s'estompent.
  highlight() {
    this.nodes.forEach((node) => node.element.classList.toggle("is-selected", node.id === this.selected))
    this.pairs.forEach(({ source, target, element }) => {
      const near = source.id === this.selected || target.id === this.selected
      element.classList.toggle("is-near", near)
      element.classList.toggle("is-dim", this.selected !== null && !near)
    })
  }

  showCounts(prefix = "") {
    this.statusTarget.textContent = this.nodes.size === 0
      ? "Aucune entité à afficher."
      : `${prefix}${plural(this.nodes.size, "entité")} · ${plural(this.pairs.length, "lien")}`
  }

  // ---------- Fiche de l'entité ----------

  select(id, { expand = false } = {}) {
    this.selected = id
    this.expandWhenLoaded = expand
    this.highlight()
    const query = new URLSearchParams({ types: this.typesValue, min_confidence: this.minConfidenceValue,
                                        limit: this.expandLimitValue })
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
    this.pointer = { node: this.nodeAt(event), startX: event.clientX, startY: event.clientY,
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
    } else if (pointer.node && event.type === "pointerup") {
      const again = this.lastClick?.id === pointer.node.id && event.timeStamp - this.lastClick.at < DOUBLE_CLICK_MS
      this.lastClick = again ? null : { id: pointer.node.id, at: event.timeStamp }
      this.select(pointer.node.id, { expand: again })
    }
  }

  key(event) {
    const node = this.nodeAt(event)
    if (!node || !["Enter", " "].includes(event.key)) return
    event.preventDefault()
    this.select(node.id)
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
    const k = clamp(this.view.k * factor, 0.3, 3)
    const ratio = k / this.view.k
    this.autoFit = false
    this.view = { k, x: x - (x - this.view.x) * ratio, y: y - (y - this.view.y) * ratio }
    this.applyView()
  }

  fit() {
    this.autoFit = true
    this.frameAll()
  }

  frameAll() {
    const nodes = [...this.nodes.values()]
    if (nodes.length === 0) return
    const xs = nodes.map((node) => node.x)
    const ys = nodes.map((node) => node.y)
    const [left, right, top, bottom] = [Math.min(...xs), Math.max(...xs), Math.min(...ys), Math.max(...ys)]
    const k = clamp(Math.min(this.svgTarget.clientWidth / (right - left + 160),
                             this.svgTarget.clientHeight / (bottom - top + 120)), 0.3, 1.6)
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
    this.svgTarget.style.setProperty("--graph-label", `${Math.min(18, 12 / k)}px`)
    this.svgTarget.classList.toggle("is-zoomed", k > 1.4)
  }
}
