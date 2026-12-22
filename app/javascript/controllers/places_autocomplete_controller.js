import { Controller } from "@hotwired/stimulus"

const CHECK_EVERY = 100 // ms
const GIVE_UP_AFTER = 10000 // ms

// Connects to data-controller="places-autocomplete"
//
// Choix de l'adresse dans les suggestions de Google, qui donnent aussi la position et
// l'identifiant du lieu. Rien n'est demandé à Google avant un clic sur « Chercher une
// adresse ». Une fois le lieu choisi, le reste du formulaire de visite apparaît (details), et
// si le lieu est déjà dans l'app, son restaurant est proposé (lookup, même origine).
export default class extends Controller {
  static targets = ["address", "button", "consent", "details", "field", "known", "knownAddress", "knownLink", "knownName",
    "latitude", "longitude", "name", "placeId", "search", "status"]
  static values = { script: String, placeholder: String, unavailable: String, lookup: String, chosen: String }

  // Sans JavaScript, le bouton ne servirait à rien : il reste caché.
  connect() {
    if (this.hasConsentTarget) this.consentTarget.hidden = false
  }

  async search() {
    // Occupé sans être désactivé : le bouton garde le focus.
    if (this.searching) return
    this.searching = true
    this.buttonTarget.setAttribute("aria-disabled", "true")
    this.statusTarget.textContent = ""

    this.loadScript()
    const loaded = await this.googlePlacesLoaded()
    this.searching = false
    if (!this.element.isConnected) return

    if (loaded) {
      this.searchTarget.focus() // le bouton va disparaître
      this.consentTarget.hidden = true
      this.fieldTarget.hidden = false
      await this.createAutocompleteElement()
      this.autocompleteElement.focus()
    } else {
      this.buttonTarget.removeAttribute("aria-disabled")
      this.statusTarget.textContent = this.unavailableValue
    }
  }

  loadScript() {
    // Déjà chargé : la page d'un formulaire refusé est remplacée sans être rechargée.
    if (this.script || window.google?.maps?.places) return

    this.failed = false
    this.script = document.createElement("script")
    this.script.src = this.scriptValue
    this.script.async = true
    // Google le reprend pour les scripts et les styles qu'il ajoute.
    this.script.nonce = document.querySelector("meta[name=csp-nonce]")?.content
    // Un autre clic réessaie.
    this.script.onerror = () => {
      this.failed = true
      this.script.remove()
      this.script = null
    }
    document.head.appendChild(this.script)
  }

  // L'adresse tapée à la main n'est plus celle de la position choisie.
  forgetPosition() {
    this.latitudeTarget.value = ""
    this.longitudeTarget.value = ""
    if (this.hasPlaceIdTarget) this.placeIdTarget.value = ""
  }

  // Le script arrive après la page, et la bibliothèque Places après le script.
  async googlePlacesLoaded() {
    for (let waited = 0; waited < GIVE_UP_AFTER; waited += CHECK_EVERY) {
      if (window.google?.maps?.places) return true
      if (this.failed) return false

      await new Promise(resolve => setTimeout(resolve, CHECK_EVERY))
    }
    return false
  }

  async createAutocompleteElement() {
    const address = this.addressTarget.value

    // Create the new PlaceAutocompleteElement
    const autocompleteElement = document.createElement("gmp-place-autocomplete")

    // Après un formulaire refusé, l'adresse déjà choisie reste affichée et envoyée.
    autocompleteElement.setAttribute("placeholder", address || this.placeholderValue)
    autocompleteElement.style.width = "100%"

    // Copy classes from the original input
    autocompleteElement.className = this.addressTarget.className

    // Replace the input with the autocomplete element
    this.addressTarget.replaceWith(autocompleteElement)
    this.autocompleteElement = autocompleteElement
    if (address) this.setAddress(address)

    await this.setupEventListeners()
  }

  async setupEventListeners() {
    // Wait for the custom element to be fully defined
    await customElements.whenDefined('gmp-place-autocomplete')

    // Add a small delay to ensure the element is fully initialized
    await new Promise(resolve => setTimeout(resolve, 100))

    // Listen for place selection - correct event name is 'gmp-select'
    this.autocompleteElement.addEventListener("gmp-select", async ({ placePrediction }) => {
      await this.handlePlaceSelect(placePrediction)
    })
  }

  async handlePlaceSelect(placePrediction) {
    if (!placePrediction) {
      console.error("No place prediction data")
      return
    }

    try {
      // Convert placePrediction to Place
      const place = placePrediction.toPlace()

      // Fetch the full place details with the fields we need
      await place.fetchFields({
        fields: ['displayName', 'formattedAddress', 'location']
      })

      await this.choosePlace(place)
    } catch (error) {
      console.error("Error fetching place details:", error)
    }
  }

  // Un lieu de Google, choisi dans les suggestions ou autour de soi (nearby_controller.js) : même
  // parcours, identifiant et position vérifiés à l'enregistrement, restaurant connu proposé.
  async choosePlace(place) {
    // Fill in the name field
    if (this.hasNameTarget && place.displayName) {
      this.nameTarget.value = place.displayName
    }

    if (place.formattedAddress) {
      if (this.autocompleteElement) {
        this.setAddress(place.formattedAddress)
      } else if (this.hasAddressTarget) {
        this.addressTarget.value = place.formattedAddress
        if (this.hasFieldTarget) this.fieldTarget.hidden = false
      }
    }

    // Get latitude and longitude
    if (place.location) {
      if (this.hasLatitudeTarget) {
        this.latitudeTarget.value = place.location.lat()
      }

      if (this.hasLongitudeTarget) {
        this.longitudeTarget.value = place.location.lng()
      }
    }

    if (this.hasPlaceIdTarget) this.placeIdTarget.value = place.id || ""
    this.showDetails()
    await this.proposeKnown(place.id, place.location, place)
  }

  // Les restaurants de Google autour d'une position, après un clic sur « Chercher autour de moi
  // chez Google » : le même script, chargé de la même façon. null si Google ne répond pas.
  async searchNearby({ latitude, longitude }, radius) {
    this.loadScript()
    if (!(await this.googlePlacesLoaded()) || typeof window.google.maps.places.Place?.searchNearby !== "function") return null

    // Arrondie comme pour l'application (4 décimales, environ 11 m), même si elle l'est déjà.
    const round = (value) => Number(value.toFixed(4))
    const { Place, SearchNearbyRankPreference } = window.google.maps.places
    const { places } = await Place.searchNearby({
      fields: ["id", "displayName", "formattedAddress", "location"],
      locationRestriction: { center: { lat: round(latitude), lng: round(longitude) }, radius },
      includedTypes: ["restaurant"],
      maxResultCount: 10,
      rankPreference: SearchNearbyRankPreference?.DISTANCE
    })
    return Array.isArray(places) ? places : []
  }

  showDetails() {
    if (!this.hasDetailsTarget) return

    this.detailsTarget.hidden = false
    this.statusTarget.textContent = this.chosenValue
  }

  // Le restaurant de ce lieu, s'il est dans l'app, à cette position, et que le compte peut le
  // choisir (sinon 404). En POST, avec le jeton du formulaire : ni le lieu ni la position ne
  // sont dans une adresse. Écrit en texte ; le lien n'est suivi que vers une adresse de l'app.
  // Sans nom ni adresse dans la réponse (restaurant pas encore relu) : ceux du lieu choisi.
  async proposeKnown(placeId, location, chosen = {}) {
    if (!this.hasKnownTarget) return

    this.knownTarget.hidden = true
    if (!placeId || !location || !this.lookupValue) return

    let known
    try {
      const response = await fetch(this.lookupValue, {
        method: "POST",
        body: new URLSearchParams({ google_place_id: placeId, latitude: location.lat(), longitude: location.lng() }),
        headers: { Accept: "application/json", "X-CSRF-Token": document.querySelector("meta[name=csrf-token]")?.content ?? "" },
        credentials: "same-origin"
      })
      if (!response.ok || response.redirected) return
      known = await response.json()
    } catch {
      return // rien de proposé : le serveur refera le contrôle à l'enregistrement
    }

    const { name, address, url } = known ?? {}
    if (typeof url !== "string" || !url.startsWith("/") || url.startsWith("//")) return

    this.knownNameTarget.textContent = name ?? chosen.displayName ?? ""
    this.knownAddressTarget.textContent = address ?? chosen.formattedAddress ?? ""
    this.knownLinkTarget.href = url
    this.knownTarget.hidden = false
  }

  // Store address in a hidden field (since we replaced the input)
  setAddress(address) {
    if (!this.hiddenAddressInput) {
      this.hiddenAddressInput = document.createElement("input")
      this.hiddenAddressInput.type = "hidden"
      this.hiddenAddressInput.name = "restaurant[address]"
      this.autocompleteElement.parentElement.appendChild(this.hiddenAddressInput)
    }
    this.hiddenAddressInput.value = address
  }
}
