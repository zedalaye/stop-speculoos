import { Controller } from "@hotwired/stimulus"
import * as L from "leaflet"

// Connects to data-controller="map"
export default class extends Controller {
  static targets = ["canvas", "icon", "status"]
  static values = {
    url: String,
    extent: String,
    labels: Object
  }

  connect() {
    // Sans JavaScript la carte reste cachée : la liste, en dessous, suffit.
    this.element.removeAttribute("hidden")

    this.map = L.map(this.canvasTarget, { zoomControl: false })
    this.frame()
    L.control.zoom({ zoomInTitle: this.labelsValue.zoomIn, zoomOutTitle: this.labelsValue.zoomOut }).addTo(this.map)
    this.map.on('popupopen', ({ popup }) => {
      popup.getElement().querySelector('.leaflet-popup-close-button')?.setAttribute('aria-label', this.labelsValue.close)
    })
    this.layers = new Map()

    L.tileLayer('https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png', {
      attribution: `&copy; <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a> ${this.escapeHtml(this.labelsValue.contributors)}`,
      maxZoom: 19
    }).addTo(this.map)

    // La carte ne charge que la zone affichée, à chaque déplacement (après une courte pause).
    this.map.on('moveend', () => {
      clearTimeout(this.timer)
      this.timer = setTimeout(() => this.loadZone(), 300)
    })
    this.loadZone()
  }

  disconnect() {
    clearTimeout(this.timer)
    this.request?.abort()
    if (this.map) {
      this.map.remove()
    }
  }

  // Cadre les restaurants que les filtres retiennent, sinon la France.
  frame() {
    const extent = this.hasExtentValue && this.extentValue ? JSON.parse(this.extentValue) : null
    if (extent) {
      this.map.fitBounds(extent, { padding: [50, 50], maxZoom: 15 })
    } else {
      this.map.setView([46.603354, 1.888334], 6)
    }
  }

  async loadZone() {
    this.request?.abort()
    this.request = new AbortController()

    const bounds = this.map.getBounds()
    const clamp = (value, limit) => Math.min(limit, Math.max(-limit, value)).toFixed(6)
    const url = new URL(this.urlValue, window.location.origin)
    url.searchParams.set('south', clamp(bounds.getSouth(), 90))
    url.searchParams.set('west', clamp(bounds.getWest(), 180))
    url.searchParams.set('north', clamp(bounds.getNorth(), 90))
    url.searchParams.set('east', clamp(bounds.getEast(), 180))

    try {
      const response = await fetch(url, { headers: { Accept: 'application/json' }, signal: this.request.signal })
      if (!response.ok) throw new Error(`HTTP error! status: ${response.status}`)

      const { restaurants, clusters } = await response.json()
      this.show(restaurants, clusters)
      this.statusTarget.textContent = clusters.length > 0 ? this.labelsValue.more : ''
    } catch (error) {
      if (error.name === 'AbortError') return
      console.error('Error loading restaurants:', error)
      this.statusTarget.textContent = this.labelsValue.unavailable
    }
  }

  // Remplace les marqueurs de la zone, en gardant ceux qui y restent (et leur bulle ouverte).
  show(restaurants, clusters) {
    const wanted = new Map()
    restaurants.forEach(restaurant => wanted.set(`r${restaurant.id}`, () => this.restaurantMarker(restaurant)))
    clusters.forEach(cluster => wanted.set(`c${cluster.latitude},${cluster.longitude},${cluster.count}`, () => this.clusterMarker(cluster)))

    this.layers.forEach((layer, key) => {
      if (!wanted.has(key)) {
        layer.remove()
        this.layers.delete(key)
      }
    })
    wanted.forEach((build, key) => {
      if (!this.layers.has(key)) this.layers.set(key, build().addTo(this.map))
    })
  }

  restaurantMarker(restaurant) {
    const { latitude, longitude, name, address, biscuit } = restaurant
    const icon = this.createIcon(this.stateOf(biscuit))

    // Le titre nomme le marqueur, avec le dernier biscuit vu en toutes lettres.
    const title = biscuit ? `${name} — ${biscuit.label}` : name
    const marker = L.marker([latitude, longitude], { icon, title })

    marker.bindPopup(`
      <div class="text-sm">
        <h3 class="title text-lg mb-1">
          <a href="/restaurants/${Number(restaurant.id)}" class="underline">${this.escapeHtml(name)}</a>
        </h3>
        <p class="mb-2 break-words">${this.escapeHtml(address)}</p>
        ${this.biscuitContent(biscuit)}
      </div>
    `)
    return marker
  }

  // Un groupe : le nombre de restaurants ; un clic (ou Entrée) zoome sur la zone qu'il couvre.
  clusterMarker({ latitude, longitude, count, bounds }) {
    const icon = L.divIcon({
      className: 'custom-marker',
      html: `<span class="map-cluster">${Number(count)}</span>`,
      iconSize: [44, 44],
      iconAnchor: [22, 22]
    })
    const title = this.labelsValue.cluster.replace('%{count}', String(Number(count)))
    const marker = L.marker([latitude, longitude], { icon, title })
    marker.on('click', () => this.map.fitBounds(bounds, { padding: [60, 60], maxZoom: 18 }))
    return marker
  }

  // Dernier biscuit vu (icône et libellé), ou rien si le restaurant n'est pas publié
  biscuitContent(biscuit) {
    if (!biscuit) return ''

    const state = this.stateOf(biscuit)
    return `<p class="adv adv-${state}">${this.iconSvg(state)}<span>${this.escapeHtml(biscuit.label)}</span></p>`
  }

  // L'état du biscuit s'il a son icône dans la page ; "pending" sinon ; "hidden" si non publié
  stateOf(biscuit) {
    if (!biscuit) return 'hidden'
    return this.iconTargets.some(target => target.dataset.name === biscuit.state) ? biscuit.state : 'pending'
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
