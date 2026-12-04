// Lancer : node --test test/javascript/nearby_test.mjs (Node 20 ou plus, aucune dépendance).
// Le contrôleur « Je suis au restaurant » (nearby_controller.js) avec un faux document, une fausse
// géolocalisation et un faux fetch : refus, liste de l'app, rien chez Google avant le clic.
import test from "node:test"
import assert from "node:assert/strict"
import { readFile } from "node:fs/promises"

const root = new URL("../../app/javascript/", import.meta.url)
const source = (await readFile(new URL("controllers/nearby_controller.js", root), "utf8"))
  .replace(/^import \{ Controller \}.*$/m, "class Controller {}")
  .replace('"places/position"', JSON.stringify(new URL("places/position.js", root).href))
  .replace('"photos/exif"', JSON.stringify(new URL("photos/exif.js", root).href))
const { default: Nearby } = await import(`data:text/javascript;base64,${Buffer.from(source).toString("base64")}`)

// Un élément réduit à ce que le contrôleur utilise.
function element(tag = "div") {
  return {
    tag, children: [], attributes: {}, hidden: true, textContent: "", listeners: {},
    append(...nodes) { this.children.push(...nodes) },
    replaceChildren() { this.children = [] },
    setAttribute(name, value) { this.attributes[name] = String(value) },
    removeAttribute(name) { delete this.attributes[name] },
    addEventListener(type, listener) { this.listeners[type] = listener },
    focus() { focused.push(this) },
    get text() { return [ this.textContent, ...this.children.map((child) => child.text) ].join(" ").trim() }
  }
}

let focused = []
globalThis.document = {
  createElement: (tag) => element(tag),
  querySelector: (selector) => selector === "meta[name=csrf-token]" ? { content: "jeton" } : null
}

const MESSAGES = {
  locating: "On cherche où tu es", reading: "On lit la photo", searching: "On cherche autour", denied: "Refusé", timeout: "Trop long",
  unavailable: "Introuvable", unsupported: "Sans position", imprecise: "Trop vague", tooMany: "Trop de recherches", failed: "Raté",
  none: "Aucun restaurant", noPhotoPosition: "Photo sans position", pending: "En attente", foundOne: "Un restaurant",
  foundOther: "{count} restaurants", choose: "Choisir", chooseNamed: "Choisir {name}", distance: "à {distance} m", veryClose: "tout près",
  googleSearching: "On demande à Google", googleUnavailable: "Google ne répond pas", googleNone: "Rien chez Google",
  expired: "Session expirée"
}

function setGeolocation(geolocation) {
  Object.defineProperty(globalThis, "navigator", { value: geolocation === undefined ? {} : { geolocation }, configurable: true, writable: true })
}

function controller({ google = true } = {}) {
  const nearby = new Nearby()
  const section = { hidden: true }
  const gallery = { files: [], events: [] }
  gallery.dispatchEvent = (event) => gallery.events.push(event)
  const outlet = {
    searched: [], chosen: [], gallery, hasNameTarget: true, nameTarget: element("input"),
    element: { closest: () => section, querySelector: (selector) => selector === "input[type=file][multiple]" ? gallery : null },
    async searchNearby(position, radius) {
      this.searched.push([ position, radius, nearby.googleButtonTarget.disabled ])
      return typeof this.places === "function" ? this.places() : this.places
    },
    async choosePlace(place) { this.chosen.push(place) },
    places: []
  }
  // Comme Stimulus : une cible absente lève une erreur.
  const missing = (name) => () => { throw new Error(`Missing target element "${name}"`) }
  for (const name of [ "googleTarget", "googleButtonTarget", "googleResultsTarget" ]) {
    const value = element(name === "googleResultsTarget" ? "ul" : "div")
    Object.defineProperty(nearby, name, google ? { value, configurable: true } : { get: missing(name), configurable: true })
  }
  Object.assign(nearby, {
    hasPanelTarget: true, panelTarget: element(), hasLocateTarget: true, locateTarget: element("button"), hasPhotoTarget: true, photoTarget: element("label"),
    photoInputTarget: { files: [], value: "C:\\fakepath\\photo.jpg" }, statusTarget: element("p"), resultsTarget: element("ul"),
    hasReloadTarget: true, reloadTarget: element("p"),
    hasGoogleTarget: google, hasGoogleResultsTarget: google, hasGoogleButtonTarget: google,
    hasPlacesAutocompleteOutlet: google, placesAutocompleteOutlet: outlet,
    urlValue: "/restaurants/nearby", radiusValue: 250, messagesValue: MESSAGES
  })
  return { nearby, outlet, section }
}

function fakeFetch(...responses) {
  const requests = []
  globalThis.fetch = async (url, options) => {
    requests.push({ url, options })
    const response = responses.shift()
    if (response instanceof Error) throw response
    return response
  }
  return requests
}

const json = (body, status = 200) => ({ ok: status < 300, status, headers: new Headers({ "Content-Type": "application/json; charset=utf-8" }), json: async () => body })
const html = (status = 200, redirected = false) => ({ ok: status < 300, status, redirected, headers: new Headers({ "Content-Type": "text/html" }),
  json: async () => { throw new SyntaxError("HTML") } })
const located = (coords) => ({ getCurrentPosition(success) { success({ coords }) } })
const refused = (code) => ({ getCurrentPosition(_success, failure) { failure({ code }) } })

test("sans géolocalisation, le bouton reste caché ; la photo reste possible", () => {
  setGeolocation(undefined)
  const { nearby } = controller()
  nearby.connect()
  assert.equal(nearby.locateTarget.hidden, true)
  assert.equal(nearby.photoTarget.hidden, false)
  assert.equal(nearby.panelTarget.hidden, false)

  setGeolocation(located({}))
  nearby.connect()
  assert.equal(nearby.locateTarget.hidden, false)
})

test("refus, délai, panne : un message clair, rien n'est envoyé, le bouton redevient libre", async () => {
  for (const [ code, message ] of [ [ 1, "Refusé" ], [ 3, "Trop long" ], [ 2, "Introuvable" ] ]) {
    setGeolocation(refused(code))
    const requests = fakeFetch()
    const { nearby, outlet } = controller()
    await nearby.locate()
    assert.equal(nearby.statusTarget.textContent, message)
    assert.equal(requests.length, 0)
    assert.equal(nearby.locateTarget.attributes["aria-disabled"], undefined)
    assert.equal(nearby.googleTarget.hidden, true, "Google proposé sans position")
    assert.equal(outlet.searched.length, 0)
  }
  setGeolocation(undefined)
  const { nearby } = controller()
  await nearby.locate()
  assert.equal(nearby.statusTarget.textContent, "Sans position")
})

test("position : POST arrondi avec le jeton, liste en texte, liens de l'app seulement, puis Google proposé sans être contacté", async () => {
  setGeolocation(located({ latitude: 45.757849, longitude: 4.832055, accuracy: 21.4 }))
  const requests = fakeFetch(json({ restaurants: [
    { name: "<b>Le Petit Café</b>", address: "1 place", distance: "à 40 m", pending: false, url: "/restaurants/1/visits/new" },
    { name: "Le mien", address: "2 rue", distance: "tout près", pending: true, url: "/restaurants/2/visits/new" },
    { name: "Ailleurs", address: "x", distance: "à 50 m", pending: false, url: "//ailleurs.test/" },
    { name: "Script", address: "x", distance: "à 60 m", pending: false, url: "javascript:alert(1)" }
  ] }))
  const { nearby, outlet } = controller()
  await nearby.locate()

  const [ { url, options } ] = requests
  assert.equal(url, "/restaurants/nearby")
  assert.equal(options.method, "POST")
  assert.equal(options.body.toString(), "latitude=45.7578&longitude=4.8321&accuracy=22")
  assert.equal(options.headers["X-CSRF-Token"], "jeton")
  assert.equal(options.credentials, "same-origin")

  const items = nearby.resultsTarget.children
  assert.equal(items.length, 2)
  assert.match(items[0].text, /<b>Le Petit Café<\/b> 1 place à 40 m Choisir/)
  assert.match(items[1].text, /Le mien 2 rue tout près En attente/)
  const link = items[0].children[1]
  assert.equal(link.href, "/restaurants/1/visits/new")
  assert.equal(link.attributes["aria-label"], "Choisir <b>Le Petit Café</b>")
  assert.equal(nearby.statusTarget.textContent, "2 restaurants")
  assert.equal(nearby.googleTarget.hidden, false)
  assert.equal(outlet.searched.length, 0, "Google contacté sans clic")
})

test("aucun restaurant, position trop vague, trop de demandes, panne du réseau", async () => {
  setGeolocation(located({ latitude: 45.7, longitude: 4.8, accuracy: 10 }))
  for (const [ response, message ] of [ [ json({ restaurants: [] }), "Aucun restaurant" ], [ json({ error: "imprecise" }, 422), "Trop vague" ],
    [ html(429), "Trop de recherches" ], [ html(500), "Raté" ], [ html(400), "Raté" ], [ new TypeError("réseau"), "Raté" ] ]) {
    fakeFetch(response)
    const { nearby } = controller()
    await nearby.locate()
    assert.equal(nearby.statusTarget.textContent, message)
    assert.equal(nearby.resultsTarget.children.length, 0)
  }
})

test("sans clé de Google, rien n'est proposé chez Google", async () => {
  setGeolocation(located({ latitude: 45.7, longitude: 4.8, accuracy: 10 }))
  fakeFetch(json({ restaurants: [] }))
  const { nearby } = controller({ google: false })
  await nearby.locate()
  assert.equal(nearby.hasGoogleTarget, false)
  await nearby.searchGoogle()
  assert.equal(nearby.statusTarget.textContent, "Aucun restaurant")
})

test("photo sans position : rien n'est envoyé, le champ est vidé", async () => {
  const requests = fakeFetch()
  const { nearby } = controller()
  nearby.photoInputTarget.files = [ new File([ "pas une photo" ], "photo.jpg", { type: "image/jpeg" }) ]
  await nearby.fromPhoto()
  assert.equal(nearby.statusTarget.textContent, "Photo sans position")
  assert.equal(nearby.photoInputTarget.value, "")
  assert.equal(requests.length, 0)
})

test("photo avec position : la position et sa précision partent, jamais le fichier", async () => {
  const photo = await readFile(new URL("../fixtures/files/gps.jpg", import.meta.url))
  const requests = fakeFetch(json({ restaurants: [] }))
  const { nearby } = controller()
  nearby.photoInputTarget.files = [ new File([ photo ], "photo.jpg", { type: "image/jpeg" }) ]
  await nearby.fromPhoto()
  assert.equal(requests[0].options.body.toString(), "latitude=45.7578&longitude=4.8320&accuracy=15")
  assert.ok(requests[0].options.body instanceof URLSearchParams)
  assert.equal(nearby.photoInputTarget.value, "")
})

test("Google après le clic : position arrondie, bouton désactivé pendant l'appel, sa liste, puis le lieu choisi rejoint le formulaire", async () => {
  setGeolocation(located({ latitude: 45.757849, longitude: 4.8320449, accuracy: 10.2 }))
  fakeFetch(json({ restaurants: [] }))
  const { nearby, outlet, section } = controller()
  await nearby.locate()

  const place = { id: "ChIJ", displayName: "Chez Léa", formattedAddress: "2 rue, 69002 Lyon", location: { lat: () => 45.7578 + 120 / 111195, lng: () => 4.832 } }
  outlet.places = [ place, { displayName: "Sans position" } ]
  await nearby.searchGoogle()
  assert.deepEqual(outlet.searched, [ [ { latitude: 45.7578, longitude: 4.832, accuracy: 11 }, 250, true ] ])
  assert.equal(focused.at(-1), nearby.googleResultsTarget, "focus perdu pendant l'appel")
  assert.equal(nearby.googleResultsTarget.children.length, 1)
  assert.match(nearby.googleResultsTarget.children[0].text, /Chez Léa 2 rue, 69002 Lyon à 120 m Choisir/)
  assert.equal(nearby.statusTarget.textContent, "Un restaurant")
  assert.equal(nearby.googleButtonTarget.disabled, true, "réactivé au même endroit")

  // Même endroit : pas de nouvel appel, la liste est redite.
  await nearby.searchGoogle()
  await Promise.all([ nearby.searchGoogle(), nearby.searchGoogle() ])
  assert.equal(outlet.searched.length, 1)
  assert.equal(nearby.statusTarget.textContent, "Un restaurant")

  const button = nearby.googleResultsTarget.children[0].children[1]
  assert.equal(button.type, "button")
  await button.listeners.click()
  assert.equal(section.hidden, false)
  assert.deepEqual(outlet.chosen, [ place ])
  assert.equal(focused.at(-1), outlet.nameTarget)
  assert.equal(outlet.gallery.events.length, 0, "photo reprise sans photo")
})

test("Google : deux clics pendant l'appel n'en font qu'un ; panne : on peut réessayer", async () => {
  setGeolocation(located({ latitude: 45.7, longitude: 4.8, accuracy: 10 }))
  fakeFetch(json({ restaurants: [] }))
  const { nearby, outlet } = controller()
  await nearby.locate()

  let release
  outlet.places = () => new Promise((resolve) => { release = () => resolve([]) })
  const first = nearby.searchGoogle()
  await nearby.searchGoogle()
  release()
  await first
  assert.equal(outlet.searched.length, 1)
  assert.equal(nearby.statusTarget.textContent, "Rien chez Google")

  fakeFetch(json({ restaurants: [] }))
  setGeolocation(located({ latitude: 45.71, longitude: 4.8, accuracy: 10 }))
  await nearby.locate() // ailleurs : un nouvel appel est possible
  assert.equal(nearby.googleButtonTarget.disabled, false)
  outlet.places = null
  await nearby.searchGoogle()
  assert.equal(nearby.statusTarget.textContent, "Google ne répond pas")
  assert.equal(nearby.googleButtonTarget.disabled, false)
  assert.equal(focused.at(-1), nearby.googleButtonTarget)
  outlet.places = () => { throw new Error("clé refusée") }
  await nearby.searchGoogle()
  assert.equal(nearby.statusTarget.textContent, "Google ne répond pas")
  assert.equal(outlet.searched.length, 3)
})

test("session finie ou jeton périmé : un message et le lien pour recharger, jamais « trop vague »", async () => {
  setGeolocation(located({ latitude: 45.7, longitude: 4.8, accuracy: 10 }))
  for (const response of [ json(null, 401), html(403), html(422), json({ error: "autre" }, 422), html(200, true), html(200) ]) {
    fakeFetch(response)
    const { nearby } = controller()
    await nearby.locate()
    assert.equal(nearby.statusTarget.textContent, "Session expirée", JSON.stringify(response))
    assert.equal(nearby.reloadTarget.hidden, false)
    assert.equal(nearby.googleTarget.hidden, true)
  }
  fakeFetch(json({ error: "imprecise" }, 422))
  const { nearby } = controller()
  await nearby.locate()
  assert.equal(nearby.statusTarget.textContent, "Trop vague")
  assert.equal(nearby.reloadTarget.hidden, true)
})

test("photo : une erreur imprévue donne un message, jamais « On cherche… » pour toujours", async () => {
  const photo = await readFile(new URL("../fixtures/files/gps.jpg", import.meta.url))
  fakeFetch(json({ restaurants: [ { name: "x", address: "y", distance: "à 10 m", url: "/restaurants/1/visits/new" } ] }))
  const { nearby } = controller()
  nearby.resultsTarget.append = () => { throw new Error("imprévu") }
  nearby.photoInputTarget.files = [ new File([ photo ], "photo.jpg", { type: "image/jpeg" }) ]
  await nearby.fromPhoto()
  assert.equal(nearby.statusTarget.textContent, "Raté")
  assert.equal(nearby.busy, false)
})

test("photo, puis un lieu de Google : la photo rejoint le champ galerie de la visite, sans sa position", async () => {
  const { readGpsPosition } = await import(new URL("photos/exif.js", root).href)
  const photo = await readFile(new URL("../fixtures/files/gps.jpg", import.meta.url))
  const transfers = []
  globalThis.DataTransfer = class { constructor() { this.list = []; this.items = { add: (file) => this.list.push(file) }; transfers.push(this) } get files() { return this.list } }
  try {
    fakeFetch(json({ restaurants: [] }))
    const { nearby, outlet } = controller()
    nearby.photoInputTarget.files = [ new File([ photo ], "tasse.jpg", { type: "image/jpeg" }) ]
    await nearby.fromPhoto()
    assert.equal(nearby.photoInputTarget.value, "")
    const place = { id: "ChIJ", displayName: "Chez Léa", formattedAddress: "2 rue", location: { lat: () => 45.7578, lng: () => 4.832 } }
    outlet.places = [ place ]
    await nearby.searchGoogle()
    await nearby.googleResultsTarget.children[0].children[1].listeners.click()

    const [ copy ] = outlet.gallery.files
    assert.equal(copy.name, "tasse.jpg")
    assert.equal(copy.type, "image/jpeg")
    assert.equal(await readGpsPosition(copy), null, "position restée dans la photo")
    assert.deepEqual(outlet.gallery.events.map((event) => [ event.type, event.bubbles ]), [ [ "input", true ], [ "change", true ] ])

    // Un champ qui a déjà une photo n'est pas touché ; la position du navigateur n'a pas de photo.
    outlet.gallery.events = []
    await nearby.googleResultsTarget.children[0].children[1].listeners.click()
    assert.equal(outlet.gallery.events.length, 0)
  } finally {
    delete globalThis.DataTransfer
  }
})
