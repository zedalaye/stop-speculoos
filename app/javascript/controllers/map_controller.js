import { Controller } from "@hotwired/stimulus"
import L from "leaflet"

// Connects to data-controller="map"
export default class extends Controller {
  static values = {
    url: String
  }

  connect() {
    // Initialize the map centered on France
    this.map = L.map(this.element).setView([46.603354, 1.888334], 6)
    this.markers = []

    // Add OpenStreetMap tile layer
    L.tileLayer('https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png', {
      attribution: '&copy; <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a> contributors',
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
      const { latitude, longitude, name, address, marker_color, speculoos_free_percentage } = restaurant

      // Create a custom icon based on marker color
      const icon = this.createColoredIcon(marker_color)

      // Create marker
      const marker = L.marker([latitude, longitude], { icon })
        .addTo(this.map)

      // Store marker reference for later cleanup
      this.markers.push(marker)

      // Create popup content
      const popupContent = `
        <div class="text-sm">
          <h3 class="font-bold text-base mb-1">${this.escapeHtml(name)}</h3>
          <p class="text-gray-600 mb-2">${this.escapeHtml(address)}</p>
          <span class="inline-flex items-center px-2 py-1 rounded-full text-xs font-medium ${this.getBadgeClass(marker_color)}">
            ${speculoos_free_percentage}% sans speculoos
          </span>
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

  createColoredIcon(color) {
    const colors = {
      green: '#10b981',   // emerald-500
      orange: '#f97316',  // orange-500
      red: '#ef4444'      // red-500
    }

    const iconColor = colors[color] || colors.orange

    return L.divIcon({
      className: 'custom-marker',
      html: `
        <div style="position: relative;">
          <svg width="32" height="42" viewBox="0 0 32 42" fill="none" xmlns="http://www.w3.org/2000/svg">
            <path d="M16 0C7.163 0 0 7.163 0 16c0 12 16 26 16 26s16-14 16-26c0-8.837-7.163-16-16-16z" fill="${iconColor}"/>
            <circle cx="16" cy="16" r="6" fill="white"/>
          </svg>
        </div>
      `,
      iconSize: [32, 42],
      iconAnchor: [16, 42],
      popupAnchor: [0, -42]
    })
  }

  getBadgeClass(color) {
    const classes = {
      green: 'bg-green-100 text-green-800',
      orange: 'bg-orange-100 text-orange-800',
      red: 'bg-red-100 text-red-800'
    }
    return classes[color] || classes.orange
  }

  escapeHtml(text) {
    const div = document.createElement('div')
    div.textContent = text
    return div.innerHTML
  }
}
