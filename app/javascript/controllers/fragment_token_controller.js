import { Controller } from "@hotwired/stimulus"

// Le jeton d'un lien reçu par e-mail est dans le fragment de l'adresse (#...), que le
// navigateur n'envoie jamais au serveur : ni chemin, ni Referer, ni journal d'accès.
// On le passe dans le formulaire, puis on l'efface de l'adresse et de l'historique.
export default class extends Controller {
  static targets = ["input", "form", "missing"]

  connect() {
    this.read()
  }

  read() {
    const token = window.location.hash.slice(1)

    if (token) {
      this.inputTarget.value = token
      history.replaceState(history.state, "", window.location.pathname)
    }

    const ready = this.inputTarget.value !== ""
    this.formTarget.hidden = !ready
    this.missingTarget.hidden = ready
  }
}
