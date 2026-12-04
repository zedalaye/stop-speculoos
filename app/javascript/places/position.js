// Position pour « Je suis au restaurant » : celle du navigateur, demandée après un clic, ou celle
// d'une photo (photos/exif.js). Elle part arrondie vers l'application, en POST, et chez Google
// seulement après un clic sur « Chercher autour de moi chez Google ». Aucune dépendance au
// document : testé avec Node (test/javascript/position_test.mjs).

export const GEOLOCATION_OPTIONS = { enableHighAccuracy: true, timeout: 15000, maximumAge: 60000 }
// Certains navigateurs ne rappellent jamais quand on ferme la demande d'autorisation sans
// répondre : au-delà, on dit que la position n'est pas venue.
export const GIVE_UP_AFTER = 45000 // ms
export const DECIMALS = 4 // environ 11 m : bien assez pour une liste à 250 m
const EARTH_RADIUS = 6371000 // m, comme Restaurant::EARTH_RADIUS

// Codes de GeolocationPositionError.
const REASONS = { 1: "denied", 2: "unavailable", 3: "timeout" }

export class PositionError extends Error {
  constructor(reason) {
    super(reason)
    this.reason = reason
  }
}

// { latitude, longitude, accuracy }, ou une PositionError dont reason vaut "unsupported",
// "denied", "unavailable" ou "timeout".
export function currentPosition(geolocation, { options = GEOLOCATION_OPTIONS, giveUpAfter = GIVE_UP_AFTER, timers = globalThis } = {}) {
  return new Promise((resolve, reject) => {
    if (typeof geolocation?.getCurrentPosition !== "function") return reject(new PositionError("unsupported"))

    let settled = false
    const finish = (position, reason) => {
      if (settled) return
      settled = true
      timers.clearTimeout(guard)
      position ? resolve(position) : reject(new PositionError(reason))
    }
    const guard = timers.setTimeout(() => finish(null, "timeout"), giveUpAfter)

    try {
      geolocation.getCurrentPosition(
        ({ coords } = {}) => {
          const position = { latitude: coords?.latitude, longitude: coords?.longitude, accuracy: coords?.accuracy }
          finish(validPosition(position) ? position : null, "unavailable")
        },
        (error) => finish(null, REASONS[error?.code] ?? "unavailable"),
        options
      )
    } catch {
      finish(null, "unavailable")
    }
  })
}

export function validPosition(position) {
  const { latitude, longitude } = position ?? {}
  return Number.isFinite(latitude) && Number.isFinite(longitude) &&
    latitude >= -90 && latitude <= 90 && longitude >= -180 && longitude <= 180
}

// Au-delà, la précision n'a plus de sens (le serveur refuse dès 500 m) : bornée, elle reste un
// nombre que le serveur lit, et la réponse dit « trop vague » plutôt que « invalide ».
export const MAX_ACCURACY = 99999 // m

// La seule position qui sort du navigateur, vers l'application comme vers Google : 4 décimales,
// précision en mètres entiers, bornée, si elle est connue.
export function roundedPosition({ latitude, longitude, accuracy }) {
  const round = (value) => Number(value.toFixed(DECIMALS))
  const position = { latitude: round(latitude), longitude: round(longitude) }
  if (Number.isFinite(accuracy) && accuracy >= 0) position.accuracy = Math.min(Math.ceil(accuracy), MAX_ACCURACY)
  return position
}

// Ce qui part vers l'application, en texte.
export function positionParams(position) {
  const { latitude, longitude, accuracy } = roundedPosition(position)
  const params = new URLSearchParams({ latitude: latitude.toFixed(DECIMALS), longitude: longitude.toFixed(DECIMALS) })
  if (accuracy !== undefined) params.set("accuracy", String(accuracy))
  return params
}

// Même endroit, même réponse : la clé d'une position arrondie.
export function positionKey(position) {
  const { latitude, longitude } = roundedPosition(position)
  return `${latitude},${longitude}`
}

// À vol d'oiseau, en mètres (haversine, comme Restaurant#distance_to).
export function distanceInMeters(from, to) {
  const radians = (degrees) => degrees * Math.PI / 180
  const lat = radians(from.latitude), otherLat = radians(to.latitude)
  const chord = Math.sin((otherLat - lat) / 2) ** 2 +
    Math.cos(lat) * Math.cos(otherLat) * Math.sin(radians(to.longitude - from.longitude) / 2) ** 2
  return 2 * EARTH_RADIUS * Math.asin(Math.sqrt(Math.min(Math.max(chord, 0), 1)))
}

// Arrondie aux 10 mètres, comme NearbyRestaurants.rounded ; 0 : moins de 10 m.
export function roundedDistance(meters) {
  return Math.round(meters / 10) * 10
}

// Texte de la distance, avec les mêmes messages que le serveur (« à {distance} m »).
export function distanceText(meters, { distance, veryClose }) {
  const value = roundedDistance(meters)
  return value === 0 ? veryClose : distance.replace("{distance}", value)
}
