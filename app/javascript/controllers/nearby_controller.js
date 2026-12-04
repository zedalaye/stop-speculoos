import { Controller } from "@hotwired/stimulus"
import { currentPosition, distanceInMeters, distanceText, positionKey, positionParams, roundedPosition } from "places/position"
import { readGpsPosition, withoutGps } from "photos/exif"

// Connects to data-controller="nearby"
//
// « Je suis au restaurant » : après un clic, la position du navigateur (ou, avec le bouton de la
// photo, celle lue dans la photo choisie, sur l'appareil) part arrondie, en POST, vers
// l'application, qui répond avec ses restaurants proches. Rien ne va chez Google avant un clic sur
// « Chercher autour de moi chez Google », qui passe par le script de places-autocomplete (outlet :
// le formulaire d'un restaurant nouveau), une fois par position. Sans JavaScript, rien de tout
// cela n'apparaît. Listes écrites en texte seulement ; un lien n'est suivi que vers une adresse
// de l'app.
export default class extends Controller {
  static targets = ["panel", "locate", "photo", "photoInput", "status", "reload", "results", "google", "googleButton", "googleResults"]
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

  // Le fichier n'est pas dans le formulaire (champ sans nom) : il n'est jamais envoyé pour la
  // recherche. On le retire du champ dès la position lue ; il reste en mémoire, pour être repris
  // sans sa position dans le champ photo de la visite si le restaurant est choisi sur cette page.
  async fromPhoto() {
    const input = this.photoInputTarget
    const file = input.files?.[0]
    if (!file || this.busy) return
    this.start(null, "reading")
    try {
      const position = await readGpsPosition(file)
      input.value = ""
      if (position) {
        this.photo = file
        await this.findInApp(position)
      } else {
        this.say(this.messagesValue.noPhotoPosition)
      }
    } catch {
      this.say(this.messagesValue.failed)
    } finally {
      this.stop(null)
    }
  }

  start(button, message) {
    this.busy = true
    // Occupé sans être désactivé : le bouton garde le focus.
    button?.setAttribute("aria-disabled", "true")
    this.position = null
    this.photo = null
    this.googleKey = null
    this.clear(this.resultsTarget)
    // Sans clé de Google, ses cibles n'existent pas (Stimulus lèverait une erreur).
    if (this.hasGoogleResultsTarget) this.clear(this.googleResultsTarget)
    if (this.hasGoogleTarget) this.googleTarget.hidden = true
    if (this.hasReloadTarget) this.reloadTarget.hidden = true
    this.say(this.messagesValue[message])
  }

  stop(button) {
    this.busy = false
    button?.removeAttribute("aria-disabled")
  }

  async findInApp(position) {
    this.say(this.messagesValue.searching)
    const response = await this.post(positionParams(position))
    const answer = await this.json(response)

    if (response?.status === 422 && answer?.error === "imprecise") return this.say(this.messagesValue.imprecise)
    if (response?.status === 429) return this.say(this.messagesValue.tooMany)
    // Session finie (401, ou renvoi vers la connexion), jeton du formulaire périmé (422 sans code)
    // ou refusé (403) : recharger la page, qui mène à la connexion si besoin puis revient ici.
    if ([ 401, 403, 422 ].includes(response?.status) || (response?.ok && !answer)) return this.expired()
    if (!response?.ok) return this.say(this.messagesValue.failed)

    const restaurants = Array.isArray(answer.restaurants) ? answer.restaurants : []
    const shown = restaurants.filter((restaurant) => this.ownUrl(restaurant?.url))
    this.position = roundedPosition(position)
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

  // Le JSON de l'application, ou null (page de connexion après un renvoi, page d'erreur…).
  async json(response) {
    if (!response || response.redirected || !(response.headers?.get("Content-Type") ?? "").includes("application/json")) return null
    try {
      return await response.json()
    } catch {
      return null
    }
  }

  expired() {
    this.say(this.messagesValue.expired)
    if (this.hasReloadTarget) this.reloadTarget.hidden = false
  }

  // Seulement avec une clé de Google et le formulaire d'un restaurant nouveau sur la page.
  offerGoogle() {
    if (!this.hasGoogleTarget || !this.hasPlacesAutocompleteOutlet) return
    this.googleTarget.hidden = false
    this.googleButtonTarget.disabled = false
  }

  // Un seul appel à Google par position : au même endroit, la liste déjà là est redite.
  async searchGoogle() {
    if (this.busy || !this.position || !this.hasPlacesAutocompleteOutlet) return
    const key = positionKey(this.position)
    if (this.googleKey === key) return this.say(this.googleCount())

    this.busy = true
    const button = this.googleButtonTarget
    const list = this.googleResultsTarget
    // Désactivé pendant l'appel ; le focus passe sur la liste, que la réponse remplit.
    list.focus()
    button.disabled = true
    this.clear(list)
    this.say(this.messagesValue.googleSearching)
    let done = false
    try {
      const places = await this.placesAutocompleteOutlet.searchNearby(this.position, this.radiusValue)
      if (!places) return this.say(this.messagesValue.googleUnavailable)

      const here = this.position
      places.filter((place) => place?.location).forEach((place) => {
        const there = { latitude: place.location.lat(), longitude: place.location.lng() }
        list.append(this.item(place.displayName ?? "", place.formattedAddress ?? "",
          distanceText(distanceInMeters(here, there), this.messagesValue), null, this.choice(place)))
      })
      this.googleKey = key
      done = true
      this.say(this.googleCount())
    } catch {
      this.say(this.messagesValue.googleUnavailable)
    } finally {
      this.busy = false
      // Après une réponse, le bouton reste désactivé pour cette position ; après un échec, on peut réessayer.
      button.disabled = done
      if (!done) button.focus()
    }
  }

  googleCount() {
    const count = this.googleResultsTarget.children.length
    return count ? this.count(count) : this.messagesValue.googleNone
  }

  // Le lieu de Google rejoint le formulaire du restaurant nouveau, comme une suggestion choisie ;
  // la photo qui a donné la position, s'il y en a une, rejoint le champ photo, sans sa position.
  async choose(place) {
    const form = this.placesAutocompleteOutlet
    const section = form.element.closest("section")
    if (section) section.hidden = false
    await form.choosePlace(place)
    if (this.photo) await this.adoptPhoto(form.element)
    if (form.hasNameTarget) form.nameTarget.focus()
  }

  // Dans le champ « galerie » de la visite, s'il est vide : le contrôleur des photos la réduit
  // ensuite comme les autres. Sans DataTransfer, ou si la copie échoue, la personne la choisit.
  async adoptPhoto(form) {
    const input = form.querySelector("input[type=file][multiple]")
    if (!input || input.files?.length || typeof DataTransfer === "undefined") return

    const copy = await withoutGps(this.photo)
    if (!copy) return
    try {
      const transfer = new DataTransfer()
      transfer.items.add(copy)
      input.files = transfer.files
      // Comme un choix fait à la main (photo-input écoute « input », événement par défaut de Stimulus).
      for (const type of [ "input", "change" ]) input.dispatchEvent(new Event(type, { bubbles: true }))
      this.photo = null
    } catch {
      // ancien navigateur : rien de repris
    }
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
