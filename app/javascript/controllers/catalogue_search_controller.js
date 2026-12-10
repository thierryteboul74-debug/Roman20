import { Controller } from "@hotwired/stimulus"

// Recherche en direct dans une collection de livres (Catalogue, Ma bibliothèque) — Roman 2.0
// - titre, auteur ou genre, sans tenir compte des accents ni des majuscules ;
// - filtre par genre (un seul à la fois), genres sans résultat désactivés ;
// - surlignage de la partie du titre ou de l'auteur qui correspond ;
// - recherche et filtre gardés dans l'URL (?q=…&genre=…) ;
// - vue grille ou liste et tri, mémorisés dans le navigateur (le tri de l'URL, s'il y en a un, prime).
const VIEW_KEY = "roman:collection-view"
const SORT_KEY = "roman:collection-sort"
const SORT_OPTIONS = new Set(["title_asc", "title_desc", "author_asc", "author_desc"])

export default class extends Controller {
  static targets = [
    "input", "item", "count", "empty", "emptyTitle", "emptyGenreHint",
    "clearQueryButton", "clearGenreButton", "genre", "grid", "viewButton", "end", "sort"
  ]

  connect() {
    this.collator = new Intl.Collator("fr", { sensitivity: "base" })
    const params = new URLSearchParams(window.location.search)
    if (params.get("q")) this.inputTarget.value = params.get("q")
    this.genre = params.get("genre") || ""
    if (!this.genreTargets.some((chip) => chip.dataset.genre === this.genre)) this.genre = ""
    this.sortOrder = SORT_OPTIONS.has(params.get("sort")) ? params.get("sort") : this.storedSort()
    if (this.hasSortTarget) this.sortTarget.value = this.sortOrder

    this.applyView(this.storedView())
    this.applySort()
    this.filter()
  }

  // Page rafraîchie par fusion (bibliothèque) : on réapplique la vue, le tri, la recherche et le filtre
  restore() {
    this.applyView(this.storedView())
    this.applySort()
    this.filter()
  }

  // Tri instantané par titre ou par auteur (ascendant / descendant)
  sort() {
    if (!this.hasSortTarget) return
    this.sortOrder = SORT_OPTIONS.has(this.sortTarget.value) ? this.sortTarget.value : "title_asc"
    try { localStorage.setItem(SORT_KEY, this.sortOrder) } catch (_) { /* stockage indisponible */ }
    this.applySort()
    this.updateUrl()
  }

  // Filtrage des livres
  filter() {
    const words = this.normalize(this.inputTarget.value).split(/\s+/).filter(Boolean)
    let visibleCount = 0

    this.itemTargets.forEach((item) => {
      const matches = this.matchesQuery(item, words) && this.matchesGenre(item, this.genre)
      item.classList.toggle("d-none", !matches)
      if (matches) visibleCount++
      this.highlight(item, words)
    })

    this.updateGenres(words)
    this.updateCount(visibleCount, words)
    this.updateEmpty(visibleCount)
    this.updateUrl()
  }

  // Efface la recherche
  clear() {
    this.inputTarget.value = ""
    this.filter()
    this.inputTarget.focus()
  }

  // Active ou désactive un genre
  toggleGenre(event) {
    const genre = event.currentTarget.dataset.genre
    this.genre = this.genre === genre ? "" : genre
    this.filter()
  }

  clearGenre() {
    this.genre = ""
    this.filter()
  }

  // Vue grille ou liste
  setView(event) {
    const view = event.currentTarget.dataset.view
    try { localStorage.setItem(VIEW_KEY, view) } catch (_) { /* stockage indisponible */ }
    this.applyView(view)
  }

  // ---------- Détails ----------

  matchesQuery(item, words) {
    const content = this.normalize(`${item.dataset.title || ""} ${item.dataset.author || ""} ${item.dataset.genres || ""}`)
    return words.every((word) => content.includes(word))
  }

  matchesGenre(item, genre) {
    if (!genre) return true
    return (item.dataset.genres || "").split("|").includes(genre)
  }

  // Un genre qui ne donnerait aucun résultat avec la recherche en cours est désactivé
  updateGenres(words) {
    this.genreTargets.forEach((chip) => {
      const genre = chip.dataset.genre
      const active = genre === this.genre
      const possible = this.itemTargets.some((item) => this.matchesQuery(item, words) && this.matchesGenre(item, genre))

      chip.classList.toggle("is-active", active)
      chip.setAttribute("aria-pressed", active ? "true" : "false")
      chip.disabled = !active && !possible
    })
  }

  updateCount(visibleCount, words) {
    const total = this.itemTargets.length
    const filtered = words.length > 0 || this.genre
    const books = (n) => `${n} ${n > 1 ? "livres" : "livre"}`

    this.countTarget.textContent = filtered && visibleCount > 0 ? `${visibleCount} sur ${books(total)}` : books(visibleCount)

    if (this.hasEndTarget) {
      this.endTarget.textContent = total > 12 && !filtered ? `Vous avez vu les ${books(total)}.` : ""
    }
  }

  updateEmpty(visibleCount) {
    const empty = visibleCount === 0 && this.itemTargets.length > 0
    const query = this.inputTarget.value.trim()

    this.emptyTarget.classList.toggle("d-none", !empty)
    if (!empty) return

    this.emptyTitleTarget.textContent = query ? `Aucun résultat pour « ${query} »` : "Aucun livre trouvé"
    this.emptyGenreHintTarget.classList.toggle("d-none", !this.genre)
    this.clearQueryButtonTarget.classList.toggle("d-none", !query)
    this.clearGenreButtonTarget.classList.toggle("d-none", !this.genre)
  }

  applySort() {
    const order = this.sortOrder || "title_asc"
    const compare = (a, b) => this.collator.compare(a, b)
    const sorted = [...this.itemTargets].sort((a, b) => {
      const aTitle = a.dataset.title || ""
      const bTitle = b.dataset.title || ""
      if (order === "title_asc") return compare(aTitle, bTitle)
      if (order === "title_desc") return compare(bTitle, aTitle)

      const aAuthor = a.dataset.author || ""
      const bAuthor = b.dataset.author || ""
      if (!aAuthor && bAuthor) return 1
      if (aAuthor && !bAuthor) return -1
      const authorCmp = order === "author_desc" ? compare(bAuthor, aAuthor) : compare(aAuthor, bAuthor)
      return authorCmp !== 0 ? authorCmp : compare(aTitle, bTitle)
    })
    sorted.forEach((item) => this.gridTarget.appendChild(item))
  }

  updateUrl() {
    const url = new URL(window.location.href)
    const query = this.inputTarget.value.trim()

    query ? url.searchParams.set("q", query) : url.searchParams.delete("q")
    this.genre ? url.searchParams.set("genre", this.genre) : url.searchParams.delete("genre")
    this.sortOrder && this.sortOrder !== "title_asc" ? url.searchParams.set("sort", this.sortOrder) : url.searchParams.delete("sort")

    if (url.href !== window.location.href) {
      window.history.replaceState(window.history.state, "", url)
    }
  }

  storedSort() {
    try {
      const stored = localStorage.getItem(SORT_KEY)
      return SORT_OPTIONS.has(stored) ? stored : "title_asc"
    } catch (_) { return "title_asc" }
  }

  storedView() {
    try { return localStorage.getItem(VIEW_KEY) === "list" ? "list" : "grid" } catch (_) { return "grid" }
  }

  applyView(view) {
    this.gridTarget.classList.toggle("book-grid--list", view === "list")
    this.viewButtonTargets.forEach((button) => {
      button.setAttribute("aria-pressed", button.dataset.view === view ? "true" : "false")
    })
  }

  // Surligne les mots recherchés dans le titre et l'auteur (texte construit nœud par nœud : aucun HTML injecté)
  highlight(item, words) {
    item.querySelectorAll("[data-search-field]").forEach((element) => {
      const text = element.dataset.searchField === "title" ? item.dataset.title : item.dataset.author
      if (text === undefined) return

      const ranges = this.matchRanges(text, words)
      element.replaceChildren()

      let position = 0
      ranges.forEach(([start, end]) => {
        if (start > position) element.append(text.slice(position, start))
        const mark = document.createElement("mark")
        mark.textContent = text.slice(start, end)
        element.append(mark)
        position = end
      })
      if (position < text.length) element.append(text.slice(position))
    })
  }

  // Positions des mots recherchés dans le texte original (accents ignorés)
  matchRanges(text, words) {
    if (words.length === 0) return []

    // Texte normalisé caractère par caractère, avec la position d'origine de chaque caractère
    let normalized = ""
    const origin = []
    Array.from(text).forEach((char, index) => {
      const plain = this.normalizeChar(char)
      for (const c of plain) {
        normalized += c
        origin.push(index)
      }
    })
    const offsets = []
    let cursor = 0
    Array.from(text).forEach((char) => { offsets.push(cursor); cursor += char.length })
    offsets.push(cursor)

    const ranges = []
    words.forEach((word) => {
      let from = normalized.indexOf(word)
      while (from !== -1) {
        const start = offsets[origin[from]]
        const end = offsets[origin[from + word.length - 1] + 1]
        ranges.push([start, end])
        from = normalized.indexOf(word, from + word.length)
      }
    })

    // Fusionne les zones qui se chevauchent
    ranges.sort((a, b) => a[0] - b[0])
    return ranges.reduce((merged, range) => {
      const last = merged[merged.length - 1]
      if (last && range[0] <= last[1]) last[1] = Math.max(last[1], range[1])
      else merged.push([...range])
      return merged
    }, [])
  }

  normalizeChar(char) {
    return char.toLowerCase().normalize("NFD").replace(/[\u0300-\u036f]/g, "")
  }

  // Ignore les accents, les majuscules et les espaces superflus
  normalize(text) {
    return text.toLowerCase().normalize("NFD").replace(/[\u0300-\u036f]/g, "").trim()
  }
}
