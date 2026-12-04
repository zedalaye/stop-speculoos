import { Controller } from "@hotwired/stimulus"
import { canShare, copyText, shareData } from "share/share"

// Connects to data-controller="share"
//
// Sans JavaScript, le bloc garde ses liens simples et le champ du lien à copier à la main. Avec,
// « Partager » (le partage du téléphone) n'apparaît que si le navigateur l'offre, et « Copier le
// lien » dès qu'il y a du JavaScript. Aucun script ni image d'un réseau social.
export default class extends Controller {
  static targets = ["native", "copy", "field", "status"]
  static values = { title: String, text: String, url: String, copied: String, copyFailed: String, shareFailed: String }

  connect() {
    if (this.hasNativeTarget) this.nativeTarget.hidden = !canShare(navigator)
    if (this.hasCopyTarget) this.copyTarget.hidden = false
  }

  async share() {
    const result = await shareData(navigator, { title: this.titleValue, text: this.textValue, url: this.urlValue })
    if (result === "failed") this.say(this.shareFailedValue)
  }

  async copy() {
    const copied = await copyText(this.urlValue, { clipboard: navigator.clipboard, field: this.hasFieldTarget ? this.fieldTarget : null, doc: document })
    this.say(copied ? this.copiedValue : this.copyFailedValue)
  }

  // Le champ du lien se sélectionne d'un clic ou au clavier.
  select() {
    this.fieldTarget.select()
  }

  say(message) {
    if (this.hasStatusTarget) this.statusTarget.textContent = message
  }
}
