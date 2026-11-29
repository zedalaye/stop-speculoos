import { Controller } from "@hotwired/stimulus"

// Refuse avant l'envoi trop de photos, des photos trop lourdes ou au format HEIC : le serveur coupe une
// requête trop grosse sans pouvoir expliquer pourquoi. Il refait toutes les vérifications.
export default class extends Controller {
  static targets = ["input", "removed"]
  static values = { maxCount: Number, maxBytes: Number, countMessage: String, sizeMessage: String, heicMessage: String }

  check() {
    const message = this.problem()
    this.inputTarget.setCustomValidity(message)
    if (message) this.inputTarget.reportValidity()
  }

  problem() {
    const files = Array.from(this.inputTarget.files)
    const kept = this.removedTargets.filter((checkbox) => !checkbox.checked).length

    if (files.length > 0 && kept + files.length > this.maxCountValue) return this.countMessageValue
    if (files.some((file) => /\.hei[cf]$/i.test(file.name))) return this.heicMessageValue
    if (files.some((file) => file.size > this.maxBytesValue)) return this.sizeMessageValue
    return ""
  }
}
