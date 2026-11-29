import { Controller } from "@hotwired/stimulus"
import * as L from "leaflet"

// Connects to data-controller="map"
export default class extends Controller {
  static targets = ["icon"]
  static values = {
    url: String,
    labels: Object
  }

  connect() {
    // Initialize the map centered on France
    this.map = L.map(this.element, { zoomControl: false }).setView([46.603354, 1.888334], 6)
    L.control.zoom({ zoomInTitle: this.labelsValue.zoomIn, zoomOutTitle: this.labelsValue.zoomOut }).addTo(this.map)
    this.map.on('popupopen', ({ popup }) => {
      popup.getElement().querySelector('.leaflet-popup-close-button')?.setAttribute('aria-label', this.labelsValue.close)
    })
    this.markers = []

    // Add OpenStreetMap tile layer
    L.tileLayer('https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png', {
      attribution: `&copy; <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a> ${this.escapeHtml(this.labelsValue.contributors)}`,
      maxZoom: 19
    }).addTo(this.map)

    // Load restaurants and add markers
    this.loadRestaurants()

    // Listen for restaurant creation events to reload markers
    this.boundReloadRestaurants = this.reloadRestaurants.bind(this)
    window.addEventListener('restaurant:created', this.boundReloadRestaurants)
  }

  disconnect() {
    // Remove event listener
    window.removeEventListener('restaurant:created', this.boundReloadRestaurants)

    // Clean up the map when the controller is disconnected
    if (this.map) {
      this.map.remove()
    }
  }

  reloadRestaurants() {
    // Clear existing markers
    this.markers.forEach(marker => marker.remove())
    this.markers = []

    // Reload restaurants
    this.loadRestaurants()
  }

  async loadRestaurants() {
    try {
      const url = this.hasUrlValue ? this.urlValue : '/restaurants.json'
      const response = await fetch(url)

      if (!response.ok) {
        throw new Error(`HTTP error! status: ${response.status}`)
      }

      const restaurants = await response.json()
      this.addMarkers(restaurants)
    } catch (error) {
      console.error('Error loading restaurants:', error)
    }
  }

  addMarkers(restaurants) {
    if (!restaurants || restaurants.length === 0) {
      return
    }

    const bounds = []

    restaurants.forEach(restaurant => {
      const { latitude, longitude, name, address, match } = restaurant

      const icon = this.createIcon(this.stateOf(match))

      // Create marker. Le titre nomme le marqueur, avec l'avantage en toutes lettres.
      const title = match ? `${name} — ${match.label}` : name
      const marker = L.marker([latitude, longitude], { icon, title })
        .addTo(this.map)

      // Store marker reference for later cleanup
      this.markers.push(marker)

      // Create popup content
      const popupContent = `
        <div class="text-sm">
          <h3 class="title text-lg mb-1">
            <a href="/restaurants/${Number(restaurant.id)}" class="underline">${this.escapeHtml(name)}</a>
          </h3>
          <p class="mb-2 break-words">${this.escapeHtml(address)}</p>
          ${this.matchContent(match)}
        </div>
      `

      marker.bindPopup(popupContent)

      bounds.push([latitude, longitude])
    })

    // Fit map to show all markers
    if (bounds.length > 0) {
      this.map.fitBounds(bounds, { padding: [50, 50] })
    }
  }

  // Avantage (icône et libellé) et notes, ou rien si le restaurant n'est pas publié
  matchContent(match) {
    if (!match) return ''

    const state = this.stateOf(match)
    const scores = match.scores.map(line => `<li class="font-bold">${this.escapeHtml(line)}</li>`).join('')
    return `
      <p class="adv adv-${state}">${this.iconSvg(state)}<span>${this.escapeHtml(match.label)}</span></p>
      <ul class="mt-2">${scores}</ul>`
  }

  // "stop", "love" ou "draw" ; "pending" tant qu'une note manque ; "hidden" si non publié
  stateOf(match) {
    if (!match) return 'hidden'
    return ['stop', 'love', 'draw'].includes(match.advantage) ? match.advantage : 'pending'
  }

  // Icône dessinée par la page (shared/_icon)
  iconSvg(name) {
    const template = this.iconTargets.find(target => target.dataset.name === name)
    return template ? template.innerHTML : ''
  }

  createIcon(state) {
    return L.divIcon({
      className: 'custom-marker',
      html: `<span class="map-pin map-pin-${state}">${this.iconSvg(state)}</span>`,
      iconSize: [36, 36],
      iconAnchor: [18, 43],
      popupAnchor: [0, -43]
    })
  }

  escapeHtml(text) {
    const div = document.createElement('div')
    div.textContent = text
    return div.innerHTML
  }
}
