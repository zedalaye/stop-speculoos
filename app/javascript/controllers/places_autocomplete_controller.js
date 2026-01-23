import { Controller } from "@hotwired/stimulus"

// Connects to data-controller="places-autocomplete"
export default class extends Controller {
  static targets = ["container", "address", "latitude", "longitude", "name"]

  async connect() {
    // Wait for Google Maps API to load
    await this.waitForGoogleMaps()

    if (!google.maps.places) {
      console.error("Google Maps Places library not loaded")
      return
    }

    // Create the autocomplete element
    this.createAutocompleteElement()
  }

  async waitForGoogleMaps() {
    // Wait for google.maps to be available
    while (typeof google === "undefined" || !google.maps) {
      await new Promise(resolve => setTimeout(resolve, 100))
    }
  }

  createAutocompleteElement() {
    console.log("Creating autocomplete element...")

    // Create the new PlaceAutocompleteElement
    const autocompleteElement = document.createElement("gmp-place-autocomplete")

    // Set attributes
    autocompleteElement.setAttribute("placeholder", this.addressTarget.placeholder)
    autocompleteElement.style.width = "100%"

    // Copy classes from the original input
    const classes = this.addressTarget.className
    autocompleteElement.className = classes

    // Replace the input with the autocomplete element
    this.addressTarget.replaceWith(autocompleteElement)
    this.autocompleteElement = autocompleteElement

    console.log("Autocomplete element created:", this.autocompleteElement)

    // Wait for the custom element to be defined and ready
    this.setupEventListeners()
  }

  async setupEventListeners() {
    // Wait for the custom element to be fully defined
    if (typeof customElements !== 'undefined') {
      await customElements.whenDefined('gmp-place-autocomplete')
      console.log("gmp-place-autocomplete element is defined")
    }

    // Add a small delay to ensure the element is fully initialized
    await new Promise(resolve => setTimeout(resolve, 100))

    console.log("Setting up event listeners...")

    // Listen for place selection - correct event name is 'gmp-select'
    this.autocompleteElement.addEventListener("gmp-select", async ({ placePrediction }) => {
      console.log("gmp-select event triggered!", placePrediction)
      await this.handlePlaceSelect(placePrediction)
    })

    console.log("Event listeners attached")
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

      console.log("Place details:", place)

      // Fill in the name field
      if (this.hasNameTarget && place.displayName) {
        this.nameTarget.value = place.displayName
      }

      // Store address in a hidden field (since we replaced the input)
      if (place.formattedAddress) {
        if (!this.hiddenAddressInput) {
          this.hiddenAddressInput = document.createElement("input")
          this.hiddenAddressInput.type = "hidden"
          this.hiddenAddressInput.name = "restaurant[address]"
          this.autocompleteElement.parentElement.appendChild(this.hiddenAddressInput)
        }
        this.hiddenAddressInput.value = place.formattedAddress
      }

      // Get latitude and longitude
      if (place.location) {
        const lat = place.location.lat()
        const lng = place.location.lng()

        console.log("Coordinates:", lat, lng)

        if (this.hasLatitudeTarget) {
          this.latitudeTarget.value = lat
        }

        if (this.hasLongitudeTarget) {
          this.longitudeTarget.value = lng
        }
      }
    } catch (error) {
      console.error("Error fetching place details:", error)
    }
  }

  handleSubmitEnd(event) {
    // Check if the submission was successful (status code 2xx)
    if (event.detail.success) {
      console.log("Form submitted successfully, dispatching restaurant:created event")
      // Dispatch custom event to reload map markers
      window.dispatchEvent(new CustomEvent('restaurant:created'))
    }
  }

  disconnect() {
    // Event listeners are cleaned up automatically when the element is removed
  }
}
