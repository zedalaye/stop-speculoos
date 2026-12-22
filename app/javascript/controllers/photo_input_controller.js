import { Controller } from "@hotwired/stimulus"
import { isHeic, maxPixels, readImageInfo, reduceImage, tooManyPixels, worthReducing } from "photos/resize"

// Réduit les photos choisies avant l'envoi (le serveur les réduit de toute façon, mais les
// téléphones récents en font 5 à 12 Mo, et jusqu'à 200 mégapixels), puis refuse trop de photos,
// des photos encore trop lourdes ou trop grandes, ou au format HEIC : le serveur les refuserait
// après un long envoi, ou couperait une requête trop grosse sans pouvoir expliquer pourquoi. Il
// refait toutes les vérifications ; ici, c'est un confort. Si la réduction échoue, la photo
// d'origine est envoyée quand le serveur peut l'accepter.
//
// Plusieurs champs (input) : appareil photo et galerie, envoyés sous le même nom. Le nombre de
// photos est celui de tous les champs. Le champ marqué required par le serveur ne l'est plus
// dès qu'un autre a une photo.
export default class extends Controller {
  static targets = ["input", "removed", "status", "chosen"]
  static values = {
    maxCount: Number, maxBytes: Number, maxSide: Number, quality: Number, maxPixelsJpeg: Number, maxPixelsProgressive: Number, maxPixelsOther: Number,
    countMessage: String, sizeMessage: String, pixelsMessage: String, heicMessage: String, preparingMessage: String,
    chosenOneMessage: String, chosenOtherMessage: String
  }

  connect() {
    this.generation = 0
    this.pending = null
    this.prepared = new WeakSet() // fichiers déjà réduits, ou à garder tels quels : inutile de recommencer
    this.infos = new WeakMap() // format et dimensions lus dans l'en-tête de chaque fichier
    this.required = this.inputTargets.filter((input) => input.required)
    this.form = this.element.closest("form")
    this.onSubmit = (event) => this.holdSubmit(event)
    this.form?.addEventListener("submit", this.onSubmit)
    this.element.classList.add("photo-input-ready") // les champs deviennent des boutons (CSS)
    this.showChosen()
  }

  disconnect() {
    this.generation++
    this.form?.removeEventListener("submit", this.onSubmit)
    this.element.classList.remove("photo-input-ready")
    if (!this.hasStatusTarget) this.status?.remove()
  }

  async check(event) {
    const generation = ++this.generation
    this.showPreparing(false)
    this.busy = true // jusqu'à la fin : un envoi demandé entre-temps attend
    this.inputTargets.forEach((input) => input.setCustomValidity(""))
    this.syncRequired()
    this.showChosen()

    for (const file of this.files()) {
      if (!this.infos.has(file)) this.infos.set(file, await readImageInfo(file))
    }
    if (generation !== this.generation) return // un autre choix a été fait entre-temps

    if (!this.countProblem() && this.canReplaceFiles()) {
      for (const input of this.inputTargets) {
        await this.reduce(input, generation)
        if (generation !== this.generation) return
      }
    }
    this.showPreparing(false)
    this.busy = false
    this.showChosen()

    const problem = this.problem()
    if (problem) this.refuse(this.inputFor(problem.file, event), problem.message)
    this.releaseSubmit()
  }

  files() {
    return this.inputTargets.flatMap((input) => Array.from(input.files))
  }

  get limits() {
    return { jpeg: this.maxPixelsJpegValue, progressive: this.maxPixelsProgressiveValue, other: this.maxPixelsOtherValue }
  }

  worthReducing(file) {
    return !this.prepared.has(file) && worthReducing(file, this.infos.get(file), this.limits)
  }

  syncRequired() {
    const chosen = this.files().length > 0
    this.required.forEach((input) => { input.required = !chosen })
  }

  // Le champ où signaler le problème : celui de la photo en cause, sinon celui qui vient de
  // changer, sinon le premier qui a des photos.
  inputFor(file, event) {
    return this.inputTargets.find((input) => file && Array.from(input.files).includes(file)) ??
      this.inputTargets.find((input) => input === event?.target) ??
      this.inputTargets.find((input) => input.files.length > 0) ?? this.inputTargets[0]
  }

  refuse(input, message) {
    input.setCustomValidity(message)
    input.reportValidity()
  }

  countProblem() {
    const count = this.files().length
    const kept = this.removedTargets.filter((checkbox) => !checkbox.checked).length
    return count > 0 && kept + count > this.maxCountValue ? this.countMessageValue : ""
  }

  problem() {
    const countProblem = this.countProblem()
    if (countProblem) return { message: countProblem }

    for (const file of this.files()) {
      if (isHeic(file)) return { file, message: this.heicMessageValue }
      const info = this.infos.get(file) // lu sur les fichiers choisis, pas sur les photos réduites
      if (tooManyPixels(info, this.limits)) return { file, message: this.pixelsText(file, info) }
      if (file.size > this.maxBytesValue) return { file, message: this.sizeText(file) }
    }
    return null
  }

  sizeText(file) {
    const format = (bytes) => this.number(bytes / 1_048_576)
    return this.sizeMessageValue
      .replace("{name}", file.name)
      .replace("{size}", format(file.size))
      .replace("{limit}", format(this.maxBytesValue))
  }

  pixelsText(file, info) {
    return this.pixelsMessageValue
      .replace("{name}", file.name)
      .replace("{size}", this.number(Math.round(info.width * info.height / 1_000_000)))
      .replace("{limit}", this.number(Math.floor(maxPixels(info, this.limits) / 1_000_000)))
  }

  number(value) {
    return new Intl.NumberFormat(document.documentElement.lang || undefined, { maximumFractionDigits: 1 }).format(value)
  }

  // Sans DataTransfer (Safari avant 14.1), les photos d'origine partent telles quelles.
  canReplaceFiles() {
    try {
      return new DataTransfer().files instanceof FileList
    } catch {
      return false
    }
  }

  async reduce(input, generation) {
    const files = Array.from(input.files)
    if (!files.some((file) => this.worthReducing(file))) return

    this.showPreparing(true)
    const reduced = []
    for (const file of files) {
      reduced.push(this.worthReducing(file) ? await this.reduced(file) : file)
      if (generation !== this.generation) return
    }
    if (reduced.some((file, index) => file !== files[index])) {
      const transfer = new DataTransfer()
      reduced.forEach((file) => transfer.items.add(file))
      input.files = transfer.files
    }
    reduced.forEach((file) => this.prepared.add(file))
  }

  async reduced(file) {
    try {
      return await reduceImage(file, { maxSide: this.maxSideValue, quality: this.qualityValue })
    } catch {
      return file // format illisible, mémoire : refusé ici si trop grand, sinon le serveur décide
    }
  }

  showPreparing(preparing) {
    const status = this.statusElement(preparing)
    if (status) status.textContent = preparing ? this.preparingMessageValue : ""
  }

  statusElement(create) {
    if (this.hasStatusTarget) return this.statusTarget
    if (create && !this.status) {
      this.status = document.createElement("p")
      this.status.setAttribute("role", "status")
      this.status.className = "mt-1 text-sm font-bold"
      this.inputTargets.at(-1).insertAdjacentElement("afterend", this.status)
    }
    return this.status
  }

  // Le nom des photos choisies : le champ lui-même, devenu bouton, ne l'affiche plus.
  showChosen() {
    if (!this.hasChosenTarget) return
    const names = this.files().map((file) => file.name)
    const message = names.length === 1 ? this.chosenOneMessageValue : this.chosenOtherMessageValue
    this.chosenTarget.textContent = names.length ? message.replace("{count}", names.length).replace("{names}", names.join(", ")) : ""
    this.chosenTarget.hidden = names.length === 0
  }

  // Envoi demandé pendant la réduction : on attend qu'elle finisse, puis on envoie.
  holdSubmit(event) {
    if (!this.busy) return
    event.preventDefault()
    event.stopImmediatePropagation()
    this.pending = { submitter: event.submitter }
  }

  releaseSubmit() {
    if (!this.pending) return
    const { submitter } = this.pending
    this.pending = null
    if (this.inputTargets.every((input) => input.checkValidity())) this.form.requestSubmit(submitter)
  }
}
