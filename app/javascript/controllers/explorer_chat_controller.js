import { Controller } from "@hotwired/stimulus"

// Roman 2.0 : chat intégré à l'Explorer (chats/_panel,
// turbo-frame « explorer_chat »).
//
// Permet de parler de ce que l'on explore sans quitter la carte.
// - Les questions proposées sur les fiches sont posées directement
//   dans le chat intégré.
// - Les conversations existantes peuvent être rouvertes dans ce cadre.
// - En dehors de l'Explorer, les liens et formulaires conservent
//   leur comportement habituel.
//
// L'événement « explorer-chat:answered » actualise le parcours
// du lecteur et la fiche de l'entité ouverte.

export default class extends Controller {
  static targets = ["characterMenu", "characterOptionTemplate"]

  connect() {
    this.onSubmit = this.onSubmit.bind(this)
    this.onClick = this.onClick.bind(this)
    this.onStream = this.onStream.bind(this)
    this.engage = () => { this.element.dataset.engaged = "" }

    document.addEventListener("submit", this.onSubmit, true)
    document.addEventListener("click", this.onClick, true)
    document.addEventListener("turbo:before-stream-render", this.onStream)

    this.element.addEventListener("turbo:submit-start", this.engage)
  }

  disconnect() {
    document.removeEventListener("submit", this.onSubmit, true)
    document.removeEventListener("click", this.onClick, true)
    document.removeEventListener("turbo:before-stream-render", this.onStream)

    this.element.removeEventListener("turbo:submit-start", this.engage)
  }

  onSubmit(event) {
    const form = event.target

    if (!form.matches("form[data-explorer-ask]")) return

    const field = this.field
    const question = form.querySelector("input[name=question]")?.value

    // Réponse en cours : on laisse ouvrir le Chat.
    if (!field || field.disabled || !question) return

    event.preventDefault()

    field.value = question

    this.expandChat()
    this.engage()

    // La question sélectionnée est posée immédiatement.
    field.form.requestSubmit()
  }

  onClick(event) {
    const link = event.target.closest("a[data-explorer-chat-link]")

    if (
      !link ||
      event.metaKey ||
      event.ctrlKey ||
      event.shiftKey ||
      event.button !== 0
    ) return

    this.expandChat()
    this.engage()
  }

  promoteCharacter({ detail: { id, name, type } }) {
    if (
      type !== "character" ||
      !this.hasCharacterMenuTarget ||
      !this.hasCharacterOptionTemplateTarget
    ) return

    const menu = this.characterMenuTarget

    menu.querySelectorAll('input[name="entity_id"]').forEach((input) => {
      if (input.value === String(id)) input.closest("form").remove()
    })

    menu.querySelectorAll(".persona-menu__selected-group").forEach((group) => {
      group.remove()
    })

    menu.querySelectorAll("[data-persona-group]").forEach((group) => {
      if (!group.querySelector("form")) group.remove()
    })

    menu.querySelector(".persona-menu__empty")?.remove()

    const group = document.createElement("div")
    group.className = "persona-menu__selected-group"

    const heading = document.createElement("h6")
    heading.className = "dropdown-header"
    heading.textContent = "Depuis la carte"

    group.append(heading)

    const option = this.characterOptionTemplateTarget.content.cloneNode(true)
    const form = option.querySelector("form")

    const entityId = document.createElement("input")
    entityId.type = "hidden"
    entityId.name = "entity_id"
    entityId.value = id

    form.append(entityId)
    form.querySelector("button").textContent = name

    group.append(option)
    menu.prepend(group)
  }

  expandChat() {
    window.dispatchEvent(new Event("explorer-chat:open"))
  }

  // Lorsque le formulaire redevient utilisable,
  // la réponse est terminée et la question journalisée.
  onStream(event) {
    if (
      event.target.getAttribute("target") !== "message_form" ||
      !this.element.querySelector("#message_form")
    ) return

    const render = event.detail.render

    event.detail.render = async (stream) => {
      await render(stream)

      if (this.field && !this.field.disabled) {
        this.dispatch("answered")
      }
    }
  }

  get field() {
    return this.element.querySelector("#message_form textarea")
  }
}
