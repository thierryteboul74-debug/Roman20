import { Controller } from "@hotwired/stimulus"

// Chat de l'Explorer (chats/_panel, turbo-frame « explorer_chat ») : on parle de ce qu'on explore sans quitter la carte.
//  - question proposée (fiche d'une entité, « Mes questions ») : formulaire marqué data-explorer-ask, pré-rempli ici
//    au lieu d'ouvrir le Chat ; le lecteur décide de l'envoyer ;
//  - conversation à rouvrir : lien marqué data-explorer-chat-link, chargé dans ce cadre (ChatsController#show) ;
//  - sans ce cadre (page ouverte seule), ces liens et formulaires gardent leur comportement : ils ouvrent le Chat.
// Le cadre est marqué data-engaged dès que le lecteur s'en sert : le champ reprend alors le focus après chaque réponse.
// Fin d'une réponse (le formulaire est rendu de nouveau utilisable par ChatResponseJob) : « explorer-chat:answered »,
// pour que « Mes questions » (barre latérale) et la fiche ouverte montrent la question qui vient d'être résolue.
export default class extends Controller {
  static targets = ["characterMenu", "characterOptionTemplate"]

  connect() {
    this.onSubmit = this.onSubmit.bind(this)
    this.onClick = this.onClick.bind(this)
    this.onStream = this.onStream.bind(this)
    this.engage = () => { this.element.dataset.engaged = "" }
    document.addEventListener("submit", this.onSubmit, true) // avant Turbo, qui ignore un envoi annulé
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
    if (!field || field.disabled || !question) return // réponse en cours : on laisse ouvrir le Chat
    event.preventDefault()
    field.value = question
    this.expandChat()
    this.engage()
    this.closeDrawer()
    field.focus()
    field.setSelectionRange(field.value.length, field.value.length)
  }

  onClick(event) {
    const link = event.target.closest("a[data-explorer-chat-link]")
    if (!link || event.metaKey || event.ctrlKey || event.shiftKey || event.button !== 0) return
    this.expandChat()
    this.engage()
    this.closeDrawer()
  }

  promoteCharacter({ detail: { id, name, type } }) {
    if (type !== "character" || !this.hasCharacterMenuTarget || !this.hasCharacterOptionTemplateTarget) return

    const menu = this.characterMenuTarget
    menu.querySelectorAll('input[name="entity_id"]').forEach((input) => {
      if (input.value === String(id)) input.closest("form").remove()
    })
    menu.querySelectorAll(".persona-menu__selected-group").forEach((group) => group.remove())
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

  // Formulaire remplacé : s'il redevient utilisable, la réponse est terminée (et la question journalisée)
  onStream(event) {
    if (event.target.getAttribute("target") !== "message_form" || !this.element.querySelector("#message_form")) return
    const render = event.detail.render
    event.detail.render = async (stream) => {
      await render(stream)
      if (this.field && !this.field.disabled) this.dispatch("answered")
    }
  }

  get field() {
    return this.element.querySelector("#message_form textarea")
  }

  // Téléphone : « Mes questions » s'ouvre en tiroir ; on le referme pour voir le chat
  closeDrawer() {
    document.documentElement.classList.remove("history-open")
  }
}
