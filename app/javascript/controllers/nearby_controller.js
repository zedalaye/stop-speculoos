import { Controller } from "@hotwired/stimulus"
import { currentPosition, distanceInMeters, distanceText, positionParams } from "places/position"
import { readGpsPosition } from "photos/exif"

// Connects to data-controller="nearby"
//
// « Je suis au restaurant » : après un clic, la position du navigateur (ou, avec le bouton de la
// photo, celle lue dans la photo choisie, sur l'appareil) part arrondie, en POST, vers
// l'application, qui répond avec ses restaurants proches. Rien ne va chez Google avant un clic sur
// « Chercher autour de moi chez Google », qui passe par le script de places-autocomplete (outlet :
// le formulaire d'un restaurant nouveau). Sans JavaScript, rien de tout cela n'apparaît.
// Listes écrites en texte seulement ; un lien n'est suivi que vers une adresse de l'app.
export default class extends Controller {
  static targets = ["panel", "locate", "photo", "photoInput", "status", "results", "google", "googleButton", "googleResults"]
  static outlets = ["places-autocomplete"]
  static values = { url: String, radius: Number, messages: Object }

  connect() {
    const geolocation = "geolocation" in navigator
    const files = typeof Blob !== "undefined" && typeof Blob.prototype.arrayBuffer === "function"
    if (this.hasLocateTarget) this.locateTarget.hidden = !geolocation
    if (this.hasPhotoTarget) this.photoTarget.hidden = !files
    if (this.hasPanelTarget) this.panelTarget.hidden = !(geolocation || files)
  }

  async locate() {
    if (this.busy) return
    this.start(this.locateTarget, "locating")
    try {
      const position = await currentPosition(navigator.geolocation)
      await this.findInApp(position)
    } catch (error) {
      this.say(this.messagesValue[error?.reason] ?? this.messagesValue.unavailable)
    } finally {
      this.stop(this.locateTarget)
    }
  }

  // Le fichier n'est pas dans le formulaire (champ sans nom) : il n'est jamais envoyé. On le
  // retire du champ dès la position lue.
  async fromPhoto() {
    const input = this.photoInputTarget
    const file = input.files?.[0]
    if (!file || this.busy) return
    this.start(null, "reading")
    try {
      const position = await readGpsPosition(file)
      input.value = ""
      if (position) {
        await this.findInApp(position)
      } else {
        this.say(this.messagesValue.noPhotoPosition)
      }
    } finally {
      this.stop(null)
    }
  }

  start(button, message) {
    this.busy = true
    // Occupé sans être désactivé : le bouton garde le focus.
    button?.setAttribute("aria-disabled", "true")
    this.position = null
    this.clear(this.resultsTarget)
    // Sans clé de Google, ses cibles n'existent pas (Stimulus lèverait une erreur).
    if (this.hasGoogleResultsTarget) this.clear(this.googleResultsTarget)
    if (this.hasGoogleTarget) this.googleTarget.hidden = true
    this.say(this.messagesValue[message])
  }

  stop(button) {
    this.busy = false
    button?.removeAttribute("aria-disabled")
  }

  async findInApp(position) {
    this.say(this.messagesValue.searching)
    const response = await this.post(positionParams(position))
    if (response?.status === 422) return this.say(this.messagesValue.imprecise)
    if (response?.status === 429) return this.say(this.messagesValue.tooMany)
    if (!response?.ok) return this.say(this.messagesValue.failed)

    const { restaurants } = await response.json()
    const shown = (Array.isArray(restaurants) ? restaurants : []).filter((restaurant) => this.ownUrl(restaurant?.url))
    this.position = position
    shown.forEach((restaurant) => this.resultsTarget.append(this.item(restaurant.name, restaurant.address, restaurant.distance,
      restaurant.pending ? this.messagesValue.pending : null, this.link(restaurant))))
    this.say(shown.length ? this.count(shown.length) : this.messagesValue.none)
    this.offerGoogle()
  }

  async post(params) {
    try {
      return await fetch(this.urlValue, {
        method: "POST",
        body: params,
        headers: { Accept: "application/json", "X-CSRF-Token": document.querySelector("meta[name=csrf-token]")?.content ?? "" },
        credentials: "same-origin"
      })
    } catch {
      return null
    }
  }

  // Seulement avec une clé de Google et le formulaire d'un restaurant nouveau sur la page.
  offerGoogle() {
    if (!this.hasGoogleTarget || !this.hasPlacesAutocompleteOutlet) return
    this.googleTarget.hidden = false
  }

  async searchGoogle() {
    if (this.busy || !this.position || !this.hasPlacesAutocompleteOutlet) return
    this.busy = true
    this.googleButtonTarget.setAttribute("aria-disabled", "true")
    this.clear(this.googleResultsTarget)
    this.say(this.messagesValue.googleSearching)
    try {
      const places = await this.placesAutocompleteOutlet.searchNearby(this.position, this.radiusValue)
      if (!places) return this.say(this.messagesValue.googleUnavailable)

      const here = this.position
      places.filter((place) => place?.location).forEach((place) => {
        const there = { latitude: place.location.lat(), longitude: place.location.lng() }
        this.googleResultsTarget.append(this.item(place.displayName ?? "", place.formattedAddress ?? "",
          distanceText(distanceInMeters(here, there), this.messagesValue), null, this.choice(place)))
      })
      this.say(this.googleResultsTarget.children.length ? this.count(this.googleResultsTarget.children.length) : this.messagesValue.googleNone)
    } catch {
      this.say(this.messagesValue.googleUnavailable)
    } finally {
      this.busy = false
      this.googleButtonTarget.removeAttribute("aria-disabled")
    }
  }

  // Le lieu de Google rejoint le formulaire du restaurant nouveau, comme une suggestion choisie.
  async choose(place) {
    const form = this.placesAutocompleteOutlet
    const section = form.element.closest("section")
    if (section) section.hidden = false
    await form.choosePlace(place)
    if (form.hasNameTarget) form.nameTarget.focus()
  }

  item(name, address, distance, status, action) {
    const item = document.createElement("li")
    item.className = "flex flex-wrap items-center justify-between gap-3 rounded-xl border-2 border-ink bg-white p-3"
    const text = document.createElement("div")
    text.className = "min-w-0 grow basis-48"
    text.append(this.line(name, "font-extrabold break-words"), this.line(address, "text-sm break-words"), this.line(distance, "text-sm font-bold"))
    if (status) text.append(this.line(status, "text-sm font-bold"))
    item.append(text, action)
    return item
  }

  line(content, className) {
    const line = document.createElement("p")
    line.className = className
    line.textContent = content
    return line
  }

  link({ name, url }) {
    const link = document.createElement("a")
    link.className = "btn btn-plain"
    link.href = url
    link.textContent = this.messagesValue.choose
    link.setAttribute("aria-label", this.messagesValue.chooseNamed.replace("{name}", name))
    return link
  }

  choice(place) {
    const button = document.createElement("button")
    button.type = "button"
    button.className = "btn btn-plain"
    button.textContent = this.messagesValue.choose
    button.setAttribute("aria-label", this.messagesValue.chooseNamed.replace("{name}", place.displayName ?? ""))
    button.addEventListener("click", () => this.choose(place))
    return button
  }

  ownUrl(url) {
    return typeof url === "string" && url.startsWith("/") && !url.startsWith("//") && !url.startsWith("/\\")
  }

  count(number) {
    return (number === 1 ? this.messagesValue.foundOne : this.messagesValue.foundOther).replace("{count}", number)
  }

  clear(list) {
    list?.replaceChildren()
  }

  say(message) {
    this.statusTarget.textContent = message ?? ""
  }
}
