import { Controller } from "@hotwired/stimulus"

const CHECK_EVERY = 100 // ms
const GIVE_UP_AFTER = 10000 // ms

// Connects to data-controller="places-autocomplete"
export default class extends Controller {
  static targets = ["address", "latitude", "longitude", "name"]

  async connect() {
    // Sans Google, le champ d'origine reste en place.
    if (await this.googlePlacesLoaded() && this.element.isConnected) {
      this.createAutocompleteElement()
    }
  }

  // Le script arrive après la page, et la bibliothèque Places après le script.
  async googlePlacesLoaded() {
    for (let waited = 0; waited < GIVE_UP_AFTER; waited += CHECK_EVERY) {
      if (window.google?.maps?.places) return true

      await new Promise(resolve => setTimeout(resolve, CHECK_EVERY))
    }
    return false
  }

  createAutocompleteElement() {
    const address = this.addressTarget.value

    // Create the new PlaceAutocompleteElement
    const autocompleteElement = document.createElement("gmp-place-autocomplete")

    // Après un formulaire refusé, l'adresse déjà choisie reste affichée et envoyée.
    autocompleteElement.setAttribute("placeholder", address || this.addressTarget.placeholder)
    autocompleteElement.style.width = "100%"

    // Copy classes from the original input
    autocompleteElement.className = this.addressTarget.className

    // Replace the input with the autocomplete element
    this.addressTarget.replaceWith(autocompleteElement)
    this.autocompleteElement = autocompleteElement
    if (address) this.setAddress(address)

    this.setupEventListeners()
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

      // Fill in the name field
      if (this.hasNameTarget && place.displayName) {
        this.nameTarget.value = place.displayName
      }

      if (place.formattedAddress) {
        this.setAddress(place.formattedAddress)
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
    } catch (error) {
      console.error("Error fetching place details:", error)
    }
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
