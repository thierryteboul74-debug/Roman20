import { Controller } from "@hotwired/stimulus"

// Roman 2.0 : dessin et navigation du graphe d'un livre (SVG, disposition concentrique calculée par d3-force :
// les entités les plus mentionnées au centre, les autres en périphérie).
//  - vue initiale : entités les plus mentionnées, liens les plus sûrs entre elles (API JSON) ;
//  - clic : fiche de l'entité, rendue par Rails dans le turbo-frame « entity_sheet », sous la carte (classe has-entity) ;
//  - « Le récit » (résumé des chapitres choisis) : turbo-frame « story_sheet », dans la zone d'information ;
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
const DENSE = 80
const TRAIL_KEY = "roman.explorationShown" // « Mon parcours sur la carte » (exploration_controller.js)
const MAX_PER_TYPE = 100  // entités d'un type sur la carte (Roman::GraphExplorer::MAX_PER_TYPE)         // au-delà, seuls les noms des grandes entités sont affichés

const RING_GAP = 150      // px entre deux cercles de la disposition concentrique
const RING_FIRST = 6      // places sur le premier cercle autour du centre ; chaque cercle suivant en offre autant de plus

const radius = (node) => 6 + Math.sqrt(node.mentions || 1) * 1.1
// Forme et taille de chaque type d'élément : un rond (personnage), un losange (lieu), un carré arrondi (organisation),
// un triangle (objet), un hexagone (autre). Le facteur agrandit les formes qui paraissent plus petites qu'un rond.
const SHAPE_SCALE = { location: 1.35, organization: 1.05, object: 1.25, other: 1.15 }
const clamp = (value, min, max) => Math.min(max, Math.max(min, value))
const plural = (count, word) => `${count} ${word}${count > 1 ? "s" : ""}`
// Comparaison de noms sans accents ni casse : « eleonore » trouve « Éléonore »
const normalize = (text) => text.normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase()
const SEARCH_RESULTS = 8  // entités proposées par la recherche sur la carte

function svg(name, attributes = {}, parent = null) {
  const element = document.createElementNS(SVG, name)
  Object.entries(attributes).forEach(([key, value]) => element.setAttribute(key, value))
  parent?.append(element)
  return element
}

export default class extends Controller {
  static targets = ["svg", "world", "edges", "nodes", "status", "sheet", "storySheet", "entity", "story", "focus", "trail",
                    "count", "range", "typeToggle", "linkCount", "expander", "trailSwitch", "toast", "talkForm",
                    "search", "searchResults"]
  static values = {
    dataUrl: String, entityUrl: String, factUrl: String, storyUrl: String,
    counts: { type: Object, default: { character: 16, location: 5 } }, // entités affichées par type
    edgeCount: { type: Number, default: 10 },
    minConfidence: { type: Number, default: 60 },
    expandLimit: { type: Number, default: 15 }, // voisins proposés par « Afficher ses liens » (la fiche en liste 6)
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
    this.showActiveCounts()
  }

  async load() {
    this.request?.abort()
    this.request = new AbortController()
    const enabled = new Set(this.types)
    const counts = this.countTargets.map((range) => {
      const count = enabled.has(range.dataset.type) ? Number(range.value) : 0
      return `${range.dataset.type}:${count}`
    }).join(",")
    const query = new URLSearchParams({ counts: counts || "none", edges: MAX_EDGES, min_confidence: 0,
                                        ...this.chapterParams })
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

  // Types affichés sur la carte (au moins une entité demandée)
  get types() {
    return this.typeToggleTargets
      .filter((toggle) => toggle.checked
        && Number(this.countTargets.find((range) => range.dataset.type === toggle.dataset.type)?.value) > 0)
      .map((toggle) => toggle.dataset.type)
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
    const enabled = new Set(this.types)
    const focusedNodes = focus.nodes.filter((node) => enabled.has(node.type))
    const nodes = new Map([...focusedNodes, ...data.nodes].map((node) => [node.id, node]))
    // Une entité nouvelle n'a pas encore de position : elle sera posée directement sur son cercle (seed)
    nodes.forEach((node, id) => {
      const { x, y, fx, fy } = previous.get(id) || {}
      this.nodes.set(id, { ...node, x, y, fx, fy })
    })
    focus.edges.forEach((edge) => this.links.set(edge.id, edge))
    this.showTotals(data.types)
    this.showActiveCounts()
    this.autoFit = true
    this.draw()
    this.showCounts()
    if (this.selected !== null) this.nodes.has(this.selected) ? this.select(this.selected) : this.close()
  }

  jitter() {
    return (Math.random() - 0.5) * 60
  }

  // Relations affichées : assez sûres, les plus sûres dans la limite choisie, plus celles ajoutées par « Afficher ses
  // liens » (pinned) et celles de la réponse mise en évidence. Épingler un lien ne libère pas de place pour un autre.
  // Chaque entité garde au moins son lien le plus sûr vers une autre entité de la carte : sinon les liens les plus
  // sûrs, tous autour des personnages principaux, laissent la moitié des entités sans aucun trait.
  visibleLinks() {
    const shown = [...this.links.values()].filter((link) => this.nodes.has(link.source) && this.nodes.has(link.target))
    const sure = shown.filter((link) => link.confidence >= this.minConfidenceValue)
    const sorted = [...sure].sort((a, b) => b.confidence - a.confidence)
    const best = sorted.slice(0, this.edgeCountValue)
    if (this.edgeCountValue > 0) {
      const linked = new Set(best.flatMap((link) => [link.source, link.target]))
      sorted.forEach((link) => {
        if (linked.has(link.source) && linked.has(link.target)) return
        best.push(link)
        linked.add(link.source).add(link.target)
      })
    }
    return new Set([...best, ...sure.filter((link) => link.pinned), ...shown.filter((link) => this.isFocusLink(link.id))])
  }

  // Ajoute entités et relations ; ce qui est déjà affiché garde sa position. Retourne le nombre d'ajouts visibles.
  merge({ nodes, edges }, aroundId = null) {
    const before = new Set([...this.visibleLinks()].map((link) => link.id))
    const anchor = this.nodes.get(aroundId) || { x: 0, y: 0 }
    const added = nodes.filter((node) => !this.nodes.has(node.id))
    added.forEach((node) => {
      this.nodes.set(node.id, { ...node, x: anchor.x + this.jitter(), y: anchor.y + this.jitter(), sprout: true })
    })
    edges.forEach((edge) => this.links.set(edge.id, { ...edge, pinned: true }))
    const linked = [...this.visibleLinks()].filter((link) => !before.has(link.id)).length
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

  // La forme du nœud (classe graph-node__dot : les couleurs viennent de _explorer_node_shapes.scss)
  buildShape(type, size, parent) {
    const reach = size * (SHAPE_SCALE[type] || 1) // demi-largeur de la forme
    const points = (list) => list.map(([x, y]) => `${x},${y}`).join(" ")
    const attributes = { class: "graph-node__dot" }
    switch (type) {
      case "location":
        return svg("polygon", { ...attributes, points: points([[0, -reach], [reach, 0], [0, reach], [-reach, 0]]) }, parent)
      case "organization":
        return svg("rect", { ...attributes, x: -reach, y: -reach, width: reach * 2, height: reach * 2, rx: reach * 0.3 }, parent)
      case "object":
        return svg("polygon", { ...attributes, points: points([[0, -reach], [reach, reach * 0.8], [-reach, reach * 0.8]]) }, parent)
      case "other":
        return svg("polygon", { ...attributes, points: points([0, 1, 2, 3, 4, 5].map((i) =>
          [Math.cos(Math.PI / 3 * i) * reach, Math.sin(Math.PI / 3 * i) * reach])) }, parent)
      default:
        return svg("circle", { ...attributes, r: size }, parent)
    }
  }

  buildNode(node) {
    const size = radius(node)
    const reach = size * (SHAPE_SCALE[node.type] || 1)
    const group = svg("g", { class: `graph-node graph-node--${node.type}`, tabindex: 0, role: "button",
                             "aria-label": node.name, "data-id": node.id }, this.nodesTarget)
    group.classList.toggle("is-large", size > 14)
    svg("circle", { class: "graph-node__ring", r: reach + 5 }, group)
    this.buildShape(node.type, size, group)
    svg("text", { y: reach + 13, "text-anchor": "middle" }, group).textContent = node.name
    svg("text", { class: "graph-node__step", x: -reach - 3, y: -reach + 2, "text-anchor": "end" }, group)
    const pin = svg("g", { class: "graph-node__pin", transform: `translate(${reach * 0.8},${-reach * 0.8})` }, group)
    svg("circle", { r: 8 }, pin)
    if (node.type === "character") {
      // Bulle de chat, visible seulement si le lecteur a déjà parlé à ce personnage (classe is-talked) : elle ouvre
      // sa conversation (talkTo)
      pin.classList.add("graph-node__pin--talk")
      svg("circle", { r: 10 }, pin)
      svg("text", { y: 0, "text-anchor": "middle" }, pin).textContent = "\uf4ad"
      svg("title", {}, pin).textContent = `Parler avec ${node.name}`
    } else {
      svg("text", { y: 4, "text-anchor": "middle" }, pin).textContent = "?"
    }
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

  // Disposition concentrique : l'entité la plus mentionnée au centre, puis des cercles de moins en moins
  // importants vers la périphérie (premier cercle : RING_FIRST places, chaque cercle suivant RING_FIRST de plus).
  // Les liens rapprochent doucement les entités liées sur leur cercle, sans les en faire sortir.
  assignRings() {
    const ranked = [...this.nodes.values()].sort((a, b) => (b.mentions || 0) - (a.mentions || 0) || a.id - b.id)
    let ring = 0
    let left = 1
    let slot = 0
    ranked.forEach((node) => {
      if (left === 0) { ring += 1; left = RING_FIRST * ring; slot = 0 }
      node.ring = ring
      node.slot = slot++
      left -= 1
    })
    this.rings = ring
    this.drawRings()
  }

  // Entités sans position (premier chargement, filtres) : posées d'emblée à leur place sur leur cercle, réparties
  // régulièrement. Partir toutes du centre les faisait exploser puis se rétracter, et le cadrage suivait ce rebond.
  seed() {
    const perRing = new Map()
    this.nodes.forEach(({ ring }) => perRing.set(ring, (perRing.get(ring) || 0) + 1))
    this.nodes.forEach((node) => {
      if (node.x !== undefined) return
      const angle = (2 * Math.PI * node.slot) / perRing.get(node.ring) + node.ring // décalage d'un cercle à l'autre
      node.x = Math.cos(angle) * node.ring * RING_GAP
      node.y = Math.sin(angle) * node.ring * RING_GAP
    })
  }

  // Cercles très discrets sous la carte : ils donnent la clé de lecture (au centre, l'essentiel)
  drawRings() {
    this.ringsGroup ||= svg("g", { class: "graph-rings", "aria-hidden": "true" })
    if (!this.ringsGroup.isConnected) this.worldTarget.prepend(this.ringsGroup)
    this.ringsGroup.replaceChildren()
    for (let ring = 1; ring <= this.rings; ring++) svg("circle", { r: ring * RING_GAP }, this.ringsGroup)
  }

  simulate(alpha) {
    const { forceSimulation, forceLink, forceManyBody, forceCollide, forceRadial } = this.d3
    this.simulation?.stop()
    this.assignRings()
    this.seed()
    // Entités ajoutées en grappe (« Afficher ses liens ») : elles s'écartent d'abord, le cadrage attend qu'elles se
    // posent. Sinon les positions sont déjà proches de l'équilibre : le cadrage suit dès la première image, sans saut.
    const nodes = [...this.nodes.values()]
    this.frameBelow = nodes.some((node) => node.sprout) ? 0.25 : Infinity
    nodes.forEach((node) => delete node.sprout)
    const links = this.pairs.map(({ source, target }) => ({ source, target }))
    this.simulation = forceSimulation(nodes)
      .force("link", forceLink(links).distance(RING_GAP).strength(0.05))
      .force("charge", forceManyBody().strength(-180).distanceMax(RING_GAP * 2))
      .force("radial", forceRadial((node) => node.ring * RING_GAP, 0, 0).strength((node) => node.ring === 0 ? 1 : 0.8))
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
    if (this.autoFit && this.simulation.alpha() < this.frameBelow) this.frameAll()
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

  // Bouton « Mon parcours » posé sur la carte : même choix que celui retenu par exploration_controller.js ;
  // enfoncé (aria-pressed) quand le parcours est montré
  trailSwitchTargetConnected(button) {
    let shown = false
    try { shown = localStorage.getItem(TRAIL_KEY) === "1" } catch (_) { /* stockage indisponible */ }
    button.setAttribute("aria-pressed", shown)
  }

  toggleTrail({ currentTarget }) {
    const shown = currentTarget.getAttribute("aria-pressed") !== "true"
    currentTarget.setAttribute("aria-pressed", shown)
    try { localStorage.setItem(TRAIL_KEY, shown ? "1" : "0") } catch (_) { /* stockage indisponible */ }
    this.dispatch("trail", { detail: { shown } })
    this.announce(shown ? "Mon parcours : les éléments déjà consultés sont entourés" : "Mon parcours masqué")
  }

  // Message discret au bas de la carte : il apparaît en glissant, reste 2,2 secondes, puis s'efface
  announce(text) {
    if (!this.hasToastTarget) return
    this.toastTarget.textContent = text
    this.toastTarget.classList.add("is-shown")
    clearTimeout(this.toastTimer)
    this.toastTimer = setTimeout(() => this.toastTarget.classList.remove("is-shown"), 2200)
  }

  // Bulle de chat d'un nœud : sa fiche s'ouvre, puis le personnage répond dans le chat
  talkTo(id) {
    this.open(id)
    this.talk()
  }

  // « Parler avec… » (fiche d'un personnage, ou bulle du nœud) : chaque personnage a sa propre conversation. Elle
  // s'ouvre dans le chat (ChatsController#create la retrouve ou la crée), puis le chat s'allume
  talk() {
    window.dispatchEvent(new Event("explorer-chat:open"))
    const chat = document.querySelector(".explorer__chat")
    const node = this.nodes.get(Number(this.selected))
    if (!chat || !node || node.type !== "character" || !this.hasTalkFormTarget) return
    // Sa conversation est déjà ouverte : rien à recharger
    if (chat.querySelector("#message_form")?.dataset.personaEntityId === String(node.id)) return this.callChat(chat)
    const frame = chat.querySelector("turbo-frame#explorer_chat")
    frame?.addEventListener("turbo:frame-load", () => this.callChat(document.querySelector(".explorer__chat")), { once: true })
    this.talkFormTarget.querySelector('input[name="entity_id"]').value = node.id
    this.talkFormTarget.requestSubmit()
  }

  // Le chat s'allume un court instant et le curseur se place dans le champ
  callChat(chat) {
    if (!chat) return
    chat.classList.remove("is-called")
    void chat.offsetWidth // relance l'animation si elle tournait encore
    chat.classList.add("is-called")
    clearTimeout(this.calling)
    this.calling = setTimeout(() => chat.classList.remove("is-called"), 1800)
    setTimeout(() => chat.querySelector("#message_form textarea:not([disabled])")?.focus(), 50)
  }

  // « Et si… ? » (fiche, en-tête) : le chat s'ouvre sur son onglet « Et si… ? », l'élément choisi en point de départ
  // (le champ s'ouvre pré-rempli : « Et si Phileas Fogg »)
  whatIf() {
    window.dispatchEvent(new Event("explorer-chat:open"))
    const chat = document.querySelector(".explorer__chat")
    if (!chat) return
    const node = this.nodes.get(Number(this.selected))
    const text = node ? `Et si ${node.name} ` : ""
    const form = chat.querySelector("form.explorer-chat__tab-form") // onglet « Et si… ? » pas encore ouvert
    if (form) {
      form.querySelector('input[name="question"]')?.remove()
      if (text) form.insertAdjacentHTML("beforeend", '<input type="hidden" name="question">')
      if (text) form.querySelector('input[name="question"]').value = text
      form.requestSubmit()
    } else {
      const field = chat.querySelector("#message_form textarea:not([disabled])")
      if (field && text) field.value = text
      field?.focus()
    }
  }

   showMap({ detail: { map, talked } }) {
    this.talked = new Set(talked || []) // personnages à qui le lecteur a déjà parlé : ils ont leur bulle de chat, même sans « Mon parcours »
    this.map = map && map.visited.length > 0 ? map : null // rien à montrer tant que rien n'est exploré
    this.paintMap()
  }

  // Une réponse vient de se terminer : le personnage de cette conversation reçoit sa bulle de chat
  markTalked() {
    const id = Number(document.querySelector(".explorer__chat #message_form")?.dataset.personaEntityId)
    if (!id) return
    this.talked = (this.talked || new Set()).add(id)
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
      element.classList.toggle("is-talked", Boolean(this.talked?.has(id)))
      element.querySelector(".graph-node__step").textContent =
        steps.filter((step) => step.id === id).map((step) => step.step).slice(-2).join(", ")
    })
    // Trait fin, un peu plus épais s'il y a plusieurs relations, ou à chaque passage du lecteur
    this.pairs.forEach(({ ids, element, lines }) => {
      const count = Math.max(0, ...ids.map((id) => passes.get(id) || 0))
      element.classList.toggle("is-trod", count > 0)
      element.classList.toggle("is-unseen", this.map !== null && count === 0)
      // Épaisseur = taille des points du pointillé : assez pour les voir, sans alourdir
      lines[0].setAttribute("stroke-width", count > 0 ? Math.min(3.5, 2 + 0.5 * count) : Math.min(2.4, 1.6 + 0.3 * (ids.length - 1)))
    })
    this.trail = steps.length > 1 ? steps.map((step) => this.nodes.get(step.id)) : []
    this.trailTarget.setAttribute("points", this.trail.map((node) => `${node.x},${node.y}`).join(" "))
  }

  // Ajoute au graphe les entités visitées et les plus proches à découvrir (types cochés seulement)
  revealMap() {
    if (!this.map || !this.d3) return
    const types = this.types
    const nodes = [...this.map.visited, ...this.map.frontier.slice(0, FRONTIER_ADDED)].filter((node) => types.includes(node.type))
    this.autoFit = true
    const added = this.merge({ nodes, edges: this.map.traversed })
    this.showCounts(added.nodes || added.links
      ? `+${plural(added.nodes, "entité")}, +${plural(added.links, "relation")} — `
      : "Votre parcours est déjà affiché — ")
  }

  showCounts(prefix = "") {
    const counts = `${prefix}${plural(this.nodes.size, "entité")} · ${plural(this.pairs.length, "lien")}`
    this.linkCountTarget.textContent = this.pairs.length
    this.statusTarget.textContent = this.nodes.size === 0 ? "Aucune entité à afficher avec ces filtres."
      : this.pairs.length === 0 ? `${counts} : affichez plus de personnages (filtres) pour voir leurs liens`
      : counts
  }

  // ---------- Filtres ----------

  closeFilterSliders({ target }) {
    const clickedSlider = target.closest?.(".graph-filters__slider")
    this.element.querySelectorAll(".graph-filters__slider[open]").forEach((slider) => {
      if (slider !== clickedSlider) slider.open = false
    })
  }

  // Curseurs à l'image des réglages (la page peut avoir été restaurée par Turbo)
  showFilters() {
    this.countTargets.forEach((range) => {
      range.value = this.countsValue[range.dataset.type] || 0
      this.showRange(range)
    })
    this.typeToggleTargets.forEach((toggle) => {
      if (toggle.dataset.initialized === "true") return
      toggle.checked = Number(this.countsValue[toggle.dataset.type] || 0) > 0
      toggle.closest(".graph-filters__type").dataset.enabled = String(toggle.checked)
      toggle.dataset.initialized = "true"
    })
    this.rangeTargets.forEach((range) => {
      range.value = this[`${range.name}Value`]
      this.showRange(range)
    })
  }

  showActiveCounts() {
    const counts = new Map()
    this.nodes.forEach(({ type }) => counts.set(type, (counts.get(type) || 0) + 1))
    this.typeToggleTargets.forEach((toggle) => {
      const count = toggle.checked ? counts.get(toggle.dataset.type) || 0 : 0
      toggle.closest(".graph-filters__type").querySelector("[data-active-count]").textContent = count
      toggle.setAttribute("aria-label", `Afficher les ${toggle.dataset.label.toLowerCase()} (${count} nœuds visibles)`)
    })
  }

  // Nombre d'entités de chaque type dans le livre (ou les chapitres choisis) : « Personnages (83) », curseur borné
  showTotals(totals) {
    this.countTargets.forEach((range) => {
      const total = totals[range.dataset.type] || 0
      range.max = Math.min(total, MAX_PER_TYPE)
      range.closest("label").querySelector("[data-total]").textContent = `(${total})`
      this.showRange(range)
    })
  }

  showRange(range) {
    range.closest("label").querySelector("output").textContent = Math.min(Number(range.value), Number(range.max))
  }

  // Un curseur par type : 0 retire ce type de la carte
  filterCount({ target: range }) {
    this.countsValue = { ...this.countsValue, [range.dataset.type]: Number(range.value) }
    this.showRange(range)
    this.reloadSoon()
  }

  // Case à cocher d'un type : seule commande qui l'active ou le masque
  filterType({ currentTarget: toggle }) {
    toggle.closest(".graph-filters__type").dataset.enabled = String(toggle.checked)
    this.showActiveCounts()
    this.reloadSoon()
  }

  // Nombre de liens dessinés (les plus sûrs d'abord) : sans recharger
  filterRange({ target: range }) {
    this[`${range.name}Value`] = Number(range.value)
    this.showRange(range)
    if (!this.d3) return
    this.draw({ alpha: 0.3 })
    this.showCounts()
  }

  // Chapitres choisis sur la frise (ou sur la présence d'une fiche) : la carte se recharge, la zone d'information
  // montre leur résumé ; la fiche ouverte reste, rechargée pour ces chapitres si l'entité y figure (load)
  changeChapters({ detail }) {
    this.chapters = detail
    this.reloadSoon()
    this.showStory()
  }

  // « Le récit » : synopsis (livre entier), résumé du chapitre ou des chapitres choisis. Marque-page actif : jamais
  // au-delà du dernier chapitre lu (StoriesController)
  showStory() {
    const query = new URLSearchParams()
    if (this.chapters) {
      query.set("from", this.chapters.from)
      query.set("to", this.chapters.to)
    }
    if (this.bookmarkActive()) query.set("bookmark", "1")
    const url = `${this.storyUrlValue}?${query}`
    if (this.storySheetTarget.getAttribute("src") !== url) this.storySheetTarget.src = url
  }

  bookmarkActive() {
    return this.element.querySelector("[data-book-strip-target=bookmark]")?.getAttribute("aria-pressed") === "true"
  }

  reloadSoon() {
    clearTimeout(this.reloadTimer)
    this.reloadTimer = setTimeout(() => { if (this.d3) this.load() }, RELOAD_MS)
  }

  // Fiche rechargée (une question vient d'être résolue : elle s'y range parmi les questions déjà posées)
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

  // ---------- Recherche sur la carte ----------

  // Entités dessinées dont le nom contient la saisie (sans tenir compte des accents ni de la casse) : les noms qui
  // commencent par la saisie d'abord, puis les plus mentionnées. Seules les entités de la carte sont cherchées :
  // elle respecte déjà les filtres, les chapitres choisis et le marque-page.
  search() {
    const query = normalize(this.searchTarget.value.trim())
    if (!query) return this.closeSearch()
    this.searchMatches = [...this.nodes.values()]
      .map((node) => ({ node, name: normalize(node.name) }))
      .filter(({ name }) => name.includes(query))
      .sort((a, b) => (b.name.startsWith(query) - a.name.startsWith(query)) || (b.node.mentions || 0) - (a.node.mentions || 0))
      .slice(0, SEARCH_RESULTS)
      .map(({ node }) => node)
    this.searchIndex = 0
    this.showSearchResults()
  }

  showSearchResults() {
    const list = this.searchResultsTarget
    list.replaceChildren(...this.searchMatches.map((node, index) => {
      const item = document.createElement("li")
      item.id = `graph_search_option_${index}`
      item.className = "graph-search__option"
      item.setAttribute("role", "option")
      item.setAttribute("aria-selected", String(index === this.searchIndex))
      const dot = document.createElement("span")
      dot.className = `entity-dot entity-dot--${node.type}`
      dot.setAttribute("aria-hidden", "true")
      item.append(dot, node.name)
      // mousedown : le champ garde le focus (pas de blur qui fermerait la liste avant le clic)
      item.addEventListener("mousedown", (event) => event.preventDefault())
      item.addEventListener("click", () => this.chooseSearch(node))
      return item
    }))
    if (this.searchMatches.length === 0) {
      const empty = document.createElement("li")
      empty.className = "graph-search__empty"
      empty.textContent = "Aucune entité de ce nom sur la carte"
      list.append(empty)
    }
    list.hidden = false
    this.searchTarget.setAttribute("aria-expanded", "true")
    if (this.searchMatches.length) this.searchTarget.setAttribute("aria-activedescendant", `graph_search_option_${this.searchIndex}`)
    else this.searchTarget.removeAttribute("aria-activedescendant")
  }

  searchKey(event) {
    const count = this.searchMatches?.length || 0
    if (event.key === "Escape") {
      this.searchTarget.value = ""
      return this.closeSearch()
    }
    if (count === 0 || this.searchResultsTarget.hidden) return
    if (["ArrowDown", "ArrowUp"].includes(event.key)) {
      event.preventDefault()
      this.searchIndex = (this.searchIndex + (event.key === "ArrowDown" ? 1 : count - 1)) % count
      this.showSearchResults()
    } else if (event.key === "Enter") {
      event.preventDefault()
      this.chooseSearch(this.searchMatches[this.searchIndex])
    }
  }

  closeSearchSoon() {
    setTimeout(() => this.closeSearch(), 150)
  }

  closeSearch() {
    this.searchMatches = []
    this.searchResultsTarget.hidden = true
    this.searchResultsTarget.replaceChildren()
    this.searchTarget.setAttribute("aria-expanded", "false")
    this.searchTarget.removeAttribute("aria-activedescendant")
  }

  // Entité choisie : sa fiche s'ouvre (geste enregistré dans le parcours), la carte se centre sur elle et la signale
  chooseSearch(node) {
    if (!this.nodes.has(node.id)) return this.closeSearch() // carte rechargée entre-temps
    this.closeSearch()
    this.searchTarget.value = ""
    this.searchTarget.blur()
    this.open(node.id)
    this.centerOn(node)
  }

  centerOn(node) {
    const k = clamp(Math.max(this.view.k, 1.1), MIN_ZOOM, 3)
    this.autoFit = false
    this.view = { k, x: -node.x * k, y: -node.y * k }
    this.applyView()
    node.element.classList.add("is-new")
    setTimeout(() => node.element.classList.remove("is-new"), 2000)
  }

  // ---------- Fiche de l'entité ----------

  // Geste du lecteur : enregistré dans son parcours (un double-clic l'est par expand)
  open(id, { expand = false } = {}) {
    if (!expand) {
      const { name, type } = this.nodes.get(id)
      this.dispatch("opened", { detail: { id, name, type } })
    }
    this.select(id, { expand })
  }

  select(id, { expand = false } = {}) {
    this.selected = id
    this.expandWhenLoaded = expand
    this.highlight()
    // Voisins de tous types : « Afficher ses liens » peut faire apparaître un lieu ou une organisation masqués
    const query = new URLSearchParams({ min_confidence: this.minConfidenceValue,
                                        limit: this.expandLimitValue, ...this.chapterParams })
    // Marque-page actif : la fiche d'un personnage ne dévoile rien au-delà du dernier chapitre lu (EntitiesController)
    if (this.bookmarkActive()) query.set("bookmark", "1")
    this.element.classList.add("has-entity")
    this.sheetTarget.src = `${this.entityUrlValue.replace("ENTITY_ID", id)}?${query}`
  }

  // La fiche vient d'arriver dans le turbo-frame
  entityTargetConnected(sheet) {
    if (this.selected === null) return this.close() // fermée entre-temps
    this.sheetTarget.scrollTop = 0
    this.showExpander()
    this.scrollToSheet()
    if (!this.expandWhenLoaded || Number(sheet.dataset.entityId) !== this.selected) return
    this.expandWhenLoaded = false
    this.expand()
  }

  // Téléphone et tablette : la fiche s'ouvre sous la carte, hors de l'écran ; la page défile jusqu'à elle
  scrollToSheet() {
    if (this.expandWhenLoaded) return // « Afficher ses liens » : on reste sur la carte
    if (!window.matchMedia("(max-width: 991.98px)").matches) return
    const reduced = window.matchMedia("(prefers-reduced-motion: reduce)").matches
    this.sheetTarget.closest(".explorer__entity")?.scrollIntoView({ behavior: reduced ? "auto" : "smooth", block: "start" })
  }

  // Ce que « Afficher ses liens » ajouterait : entités absentes de la carte, liens pas encore dessinés
  pending() {
    const { nodes, edges } = JSON.parse(this.entityTarget.dataset.neighbours)
    const drawn = new Set([...this.visibleLinks()].map((link) => link.id))
    return { nodes: nodes.filter((node) => !this.nodes.has(node.id)).length,
             links: edges.filter((edge) => !drawn.has(edge.id)).length, total: edges.length }
  }

  // Le bouton dit ce qu'il fera : « Afficher ses liens (+3) », ou pourquoi il n'y a rien à faire
  showExpander() {
    if (!this.hasExpanderTarget || !this.hasEntityTarget) return
    const { nodes, links, total } = this.pending()
    const label = this.expanderTarget.querySelector("span")
    this.expanderTarget.disabled = nodes + links === 0
    label.textContent = total === 0 ? "Aucun lien connu"
      : nodes + links === 0 ? "Liens déjà affichés"
      : `Afficher ses liens (+${nodes || links})`
  }

  // Ajoute ses voisins et ses liens ; les nouveaux venus clignotent un instant, la vue s'élargit pour les montrer
  expand() {
    const id = Number(this.entityTarget.dataset.entityId)
    this.dispatch("expanded", { detail: { id } })
    const before = new Set(this.nodes.keys())
    const added = this.merge(JSON.parse(this.entityTarget.dataset.neighbours), id)
    const fresh = [...this.nodes.values()].filter((node) => !before.has(node.id))
    fresh.forEach(({ element }) => {
      element.classList.add("is-new")
      setTimeout(() => element.classList.remove("is-new"), 2000)
    })
    if (fresh.length) this.autoFit = true
    this.highlight()
    this.showExpander()
    this.showCounts(added.nodes || added.links
      ? `+${plural(added.nodes, "entité")}, +${plural(added.links, "lien")} — `
      : "")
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

  // Citation d'un lien ouverte depuis la fiche : signalée au parcours du lecteur (exploration_controller.js)
  quote({ currentTarget: { dataset } }) {
    this.dispatch("quoted", { detail: { relationId: dataset.relationId, chunkId: dataset.chunkId } })
  }

  storyTargetConnected() {
    this.storySheetTarget.scrollTop = 0
  }

  // Fiche fermée : sa zone, sous la carte, se libère
  close() {
    this.selected = null
    this.expandWhenLoaded = false
    this.highlight()
    this.element.classList.remove("has-entity")
    this.sheetTarget.removeAttribute("src")
    this.sheetTarget.replaceChildren()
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
    // Deux doigts : pincer pour zoomer (pinchMove) ; le geste à un doigt est abandonné
    this.touches ||= new Map()
    this.touches.set(event.pointerId, { x: event.clientX, y: event.clientY })
    if (this.touches.size === 2) {
      this.pointer = null
      this.pinchDistance = this.touchesDistance()
      return
    }
    this.pointer = { node: this.nodeAt(event), talk: Boolean(event.target.closest(".graph-node__pin--talk")), relationId: event.target.closest(".graph-edge")?.dataset.relationId, startX: event.clientX, startY: event.clientY,
                     viewX: this.view.x, viewY: this.view.y, moved: false }
  }

  drag(event) {
    if (this.touches?.has(event.pointerId)) this.touches.set(event.pointerId, { x: event.clientX, y: event.clientY })
    if (this.pinchDistance) return this.pinchMove()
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

  // Pincer : l'écart entre les deux doigts donne le zoom, autour du milieu des deux doigts
  pinchMove() {
    if (this.touches.size !== 2) return
    const [a, b] = [...this.touches.values()]
    const distance = this.touchesDistance()
    const box = this.svgTarget.getBoundingClientRect()
    this.zoomBy(distance / this.pinchDistance, (a.x + b.x) / 2 - box.left - box.width / 2, (a.y + b.y) / 2 - box.top - box.height / 2)
    this.pinchDistance = distance
  }

  touchesDistance() {
    const [a, b] = [...this.touches.values()]
    return Math.max(1, Math.hypot(a.x - b.x, a.y - b.y))
  }

  release(event) {
    this.touches?.delete(event.pointerId)
    if (this.pinchDistance) { // fin d'un pincement : aucun clic sur un nœud
      if (this.touches.size < 2) this.pinchDistance = 0
      this.pointer = null
      return
    }
    const pointer = this.pointer
    this.pointer = null
    if (!pointer) return
    if (pointer.moved) {
      this.simulation?.alphaTarget(0)
    } else if (event.type !== "pointerup") {
      return // geste interrompu par le navigateur
    } else if (pointer.relationId) {
      this.openLink(Number(pointer.relationId))
    } else if (pointer.node && pointer.talk) {
      this.talkTo(pointer.node.id) // la bulle de chat du nœud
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
    // L'en-tête posé sur la carte (titre, « Mon parcours ») et les boutons de zoom en masquent le haut et le bas :
    // on cadre entre les deux
    const header = this.element.querySelector(".graph__overlay--start")
    const zoom = this.element.querySelector(".graph__overlay--bottom")
    const above = header ? header.offsetTop + header.offsetHeight : 0
    const below = zoom ? this.svgTarget.clientHeight - zoom.offsetTop : 0
    const k = clamp(Math.min(this.svgTarget.clientWidth / (right - left + 160),
                             (this.svgTarget.clientHeight - above - below) / (bottom - top + 60)), MIN_ZOOM, 1.6)
    this.view = { k, x: -((left + right) / 2) * k, y: -((top + bottom) / 2) * k + (above - below) / 2 }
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
