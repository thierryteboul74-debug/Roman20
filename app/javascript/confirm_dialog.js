import { Turbo } from "@hotwired/turbo-rails"

// Roman 2.0 : les confirmations (data-turbo-confirm) s'ouvrent dans une fenêtre de l'application
// (shared/_confirm_dialog) au lieu de la boîte du navigateur, pour garder l'immersion.
// Données facultatives du formulaire : data-confirm-detail, data-confirm-button, data-confirm-tone="danger".
// Sans la fenêtre dans la page, on revient à la boîte du navigateur.
Turbo.config.forms.confirm = (message, form) => {
  const dialog = document.getElementById("confirm_dialog")
  if (!dialog?.showModal) return Promise.resolve(window.confirm(message))

  const data = form?.dataset || {}
  const detail = dialog.querySelector(".confirm-dialog__detail")
  const confirm = dialog.querySelector(".confirm-dialog__confirm")
  dialog.querySelector(".confirm-dialog__title").textContent = message
  detail.textContent = data.confirmDetail || ""
  detail.hidden = !data.confirmDetail
  confirm.textContent = data.confirmButton || "Confirmer"
  confirm.classList.toggle("btn-danger", data.confirmTone === "danger")
  confirm.classList.toggle("btn-primary", data.confirmTone !== "danger")
  dialog.returnValue = ""
  dialog.showModal()

  return new Promise((resolve) => {
    dialog.addEventListener("close", () => resolve(dialog.returnValue === "confirm"), { once: true })
  })
}

// Clic sur le fond : annuler
document.addEventListener("click", (event) => {
  if (event.target.id === "confirm_dialog") event.target.close("cancel")
})
