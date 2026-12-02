import { Controller } from "@hotwired/stimulus"
import { isHeic, reduceImage, worthReducing } from "photos/resize"

// Réduit les photos choisies avant l'envoi (le serveur les réduit de toute façon, mais les
// téléphones récents en font 5 à 12 Mo), puis refuse trop de photos, des photos encore trop
// lourdes ou au format HEIC : le serveur coupe une requête trop grosse sans pouvoir expliquer
// pourquoi. Il refait toutes les vérifications ; ici, c'est un confort. Si la réduction échoue,
// la photo d'origine est envoyée et le serveur décide.
export default class extends Controller {
  static targets = ["input", "removed"]
  static values = {
    maxCount: Number, maxBytes: Number, maxSide: Number, quality: Number,
    countMessage: String, sizeMessage: String, heicMessage: String, preparingMessage: String
  }

  connect() {
    this.generation = 0
    this.pending = null
    this.prepared = new WeakSet() // fichiers déjà réduits : inutile de recommencer
    this.form = this.element.closest("form")
    this.onSubmit = (event) => this.holdSubmit(event)
    this.form?.addEventListener("submit", this.onSubmit)
  }

  disconnect() {
    this.generation++
    this.form?.removeEventListener("submit", this.onSubmit)
    this.status?.remove()
  }

  async check() {
    const generation = ++this.generation
    this.showPreparing(false)
    this.inputTarget.setCustomValidity("")

    if (!this.countProblem() && this.canReplaceFiles()) {
      const files = Array.from(this.inputTarget.files)
      if (files.some((file) => this.worthReducing(file))) await this.reduce(files, generation)
      if (generation !== this.generation) return // un autre choix a été fait entre-temps
    }

    const problem = this.problem()
    if (problem) this.refuse(problem)
    this.releaseSubmit()
  }

  worthReducing(file) {
    return !this.prepared.has(file) && worthReducing(file)
  }

  refuse(message) {
    this.inputTarget.setCustomValidity(message)
    this.inputTarget.reportValidity()
  }

  countProblem() {
    const count = this.inputTarget.files.length
    const kept = this.removedTargets.filter((checkbox) => !checkbox.checked).length
    return count > 0 && kept + count > this.maxCountValue ? this.countMessageValue : ""
  }

  problem() {
    const files = Array.from(this.inputTarget.files)
    const countProblem = this.countProblem()
    if (countProblem) return countProblem
    if (files.some(isHeic)) return this.heicMessageValue

    const heavy = files.find((file) => file.size > this.maxBytesValue)
    return heavy ? this.sizeText(heavy) : ""
  }

  sizeText(file) {
    const format = (bytes) => new Intl.NumberFormat(document.documentElement.lang || undefined, { maximumFractionDigits: 1 }).format(bytes / 1_048_576)
    return this.sizeMessageValue
      .replace("{name}", file.name)
      .replace("{size}", format(file.size))
      .replace("{limit}", format(this.maxBytesValue))
  }

  // Sans DataTransfer (Safari avant 14.1), les photos d'origine partent telles quelles.
  canReplaceFiles() {
    try {
      return new DataTransfer().files instanceof FileList
    } catch {
      return false
    }
  }

  async reduce(files, generation) {
    this.showPreparing(true)
    const reduced = []
    for (const file of files) {
      reduced.push(this.worthReducing(file) ? await this.reduced(file) : file)
      if (generation !== this.generation) return
    }
    if (reduced.some((file, index) => file !== files[index])) {
      const transfer = new DataTransfer()
      reduced.forEach((file) => transfer.items.add(file))
      this.inputTarget.files = transfer.files
    }
    reduced.forEach((file) => this.prepared.add(file))
    this.showPreparing(false)
  }

  async reduced(file) {
    try {
      return await reduceImage(file, { maxSide: this.maxSideValue, quality: this.qualityValue })
    } catch {
      return file // format illisible, mémoire : le serveur décide
    }
  }

  showPreparing(preparing) {
    this.preparing = preparing
    if (preparing && !this.status) {
      this.status = document.createElement("p")
      this.status.setAttribute("role", "status")
      this.status.className = "mt-1 text-sm font-bold"
      this.inputTarget.insertAdjacentElement("afterend", this.status)
    }
    if (this.status) this.status.textContent = preparing ? this.preparingMessageValue : ""
  }

  // Envoi demandé pendant la réduction : on attend qu'elle finisse, puis on envoie.
  holdSubmit(event) {
    if (!this.preparing) return
    event.preventDefault()
    event.stopImmediatePropagation()
    this.pending = { submitter: event.submitter }
  }

  releaseSubmit() {
    if (!this.pending) return
    const { submitter } = this.pending
    this.pending = null
    if (this.inputTarget.checkValidity()) this.form.requestSubmit(submitter)
  }
}
