import { Controller } from "@hotwired/stimulus"

const STALLED_AFTER = 120_000 // ms sans rien envoyer ni recevoir
const ANNOUNCE_EVERY = 25 // %, pour ne pas saturer un lecteur d'écran

// Connects to data-controller="visit-upload"
//
// Envoie le formulaire de visite en montrant la progression, un seul envoi à la fois : sur une
// connexion lente, un second appui le reprenait à zéro, ou créait un doublon. XMLHttpRequest,
// car fetch ne dit rien de l'avancement d'un envoi. Le serveur répond à une visite enregistrée
// par l'adresse de la suite (VisitUploads), et à un formulaire refusé par la page, affichée ici.
export default class extends Controller {
  static targets = ["progress", "label", "bar", "announce", "error"]
  static values = {
    sendingNone: String, sendingOne: String, sendingOther: String, saving: String, button: String,
    failed: String, refused: String, busy: String, crowded: String, stalledAfter: { type: Number, default: STALLED_AFTER }
  }

  connect() {
    // Sur document : après les écouteurs du formulaire, dont celui de photo_input, qui retient
    // l'envoi tant que les photos ne sont pas réduites.
    this.onSubmit = (event) => this.submit(event)
    // Retour à la page par « Précédent », telle qu'elle a été quittée.
    this.onPageShow = (event) => { if (event.persisted) this.unlock() }
    document.addEventListener("submit", this.onSubmit)
    window.addEventListener("pageshow", this.onPageShow)
  }

  disconnect() {
    document.removeEventListener("submit", this.onSubmit)
    window.removeEventListener("pageshow", this.onPageShow)
    const request = this.request
    this.unlock()
    request?.abort()
  }

  submit(event) {
    if (event.target !== this.element || event.defaultPrevented) return
    event.preventDefault()
    if (this.request) return

    const data = new FormData(this.element)
    const photos = Array.from(data.values()).filter((value) => value instanceof File && value.size > 0).length
    this.message = [this.sendingNoneValue, this.sendingOneValue, this.sendingOtherValue][Math.min(photos, 2)]

    const request = new XMLHttpRequest()
    this.request = request
    this.lock(event.submitter)
    this.errorTarget.textContent = ""
    this.announced = -1
    this.progress(0)

    request.open("POST", this.element.getAttribute("action"))
    request.setRequestHeader("Accept", "text/html")
    request.setRequestHeader("X-Visit-Upload", "1")
    request.upload.onprogress = (progress) => {
      if (this.request !== request) return
      this.watch()
      if (progress.lengthComputable) this.progress(Math.floor(progress.loaded * 100 / progress.total))
    }
    request.upload.onload = () => { if (this.request === request) this.progress(100) }
    request.onprogress = () => { if (this.request === request) this.watch() }
    request.onload = () => { if (this.request === request) this.receive(request) }
    request.onerror = request.onabort = () => { if (this.request === request) this.fail(this.failedValue) }
    this.watch()
    request.send(data)
  }

  // Une connexion mobile peut rester ouverte sans plus rien transmettre.
  watch() {
    clearTimeout(this.watchdog)
    this.watchdog = setTimeout(() => this.request?.abort(), this.stalledAfterValue)
  }

  progress(percent) {
    this.progressTarget.hidden = false
    this.barTarget.value = percent
    const text = percent < 100 ? this.message.replace("{percent}", percent) : this.savingValue
    this.labelTarget.textContent = text

    const step = percent - percent % ANNOUNCE_EVERY
    if (step > this.announced) {
      this.announced = step
      this.announceTarget.textContent = text
    }
  }

  receive(request) {
    clearTimeout(this.watchdog)
    const location = request.getResponseHeader("X-Upload-Location")
    if (request.status === 201 && location) {
      window.location.assign(location) // le bouton reste bloqué jusqu'à la page suivante
    } else if (!this.showRefusedForm(request)) {
      const { status } = request
      this.fail(status === 429 ? this.busyValue : status === 503 ? this.crowdedValue : status >= 400 && status < 500 && status !== 408 ? this.refusedValue : this.failedValue)
    }
  }

  // Formulaire réaffiché avec ses erreurs : la page reçue remplace celle-ci, sans recharger.
  showRefusedForm(request) {
    if (![422, 429].includes(request.status)) return false

    const page = new DOMParser().parseFromString(request.responseText, "text/html")
    if (!page.querySelector("[data-controller~=visit-upload]")) return false

    this.request = null
    document.title = page.title
    document.body.replaceWith(document.adoptNode(page.body))
    const alert = Array.from(document.querySelectorAll("#error_explanation, .flash, [role=alert]")).find((element) => element.textContent.trim())
    if (alert) {
      alert.tabIndex = -1
      alert.focus()
      alert.scrollIntoView({ block: "center" })
    }
    return true
  }

  fail(message) {
    this.unlock()
    this.errorTarget.textContent = message
  }

  // aria-disabled et pas disabled : le bouton garde le focus (voir application.js).
  lock(submitter) {
    this.button = submitter ?? this.element.querySelector("[type=submit]")
    if (!this.button) return
    this.buttonText = this.button.value
    this.button.value = this.buttonValue
    this.button.setAttribute("aria-disabled", "true")
    this.element.setAttribute("aria-busy", "true")
  }

  unlock() {
    clearTimeout(this.watchdog)
    this.request = null
    if (this.hasProgressTarget) this.progressTarget.hidden = true
    if (this.hasAnnounceTarget) this.announceTarget.textContent = ""
    this.element.removeAttribute("aria-busy")
    if (!this.button) return
    this.button.value = this.buttonText
    this.button.removeAttribute("aria-disabled")
    this.button = null
  }
}
