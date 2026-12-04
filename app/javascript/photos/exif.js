// Position GPS d'une photo JPEG, lue dans le navigateur sur le fichier d'origine (la réduction des
// photos, photos/resize.js, retire l'EXIF), seulement après l'accord de la personne (bouton
// « Retrouver le restaurant avec la position d'une photo »). Le fichier n'est ni envoyé ni gardé.
//
// Lecture bornée : les MAX_BYTES premiers octets seulement, segments, entrées et décalages
// vérifiés un à un ; tout ce qui sort des bornes donne null. PNG, WebP et autres : null.

export const MAX_BYTES = 256 * 1024 // l'EXIF est en tête de fichier, dans un segment de 64 Ko au plus
const MAX_SEGMENTS = 64
const MAX_ENTRIES = 256

const TAGS = { gpsPointer: 0x8825, latitudeRef: 1, latitude: 2, longitudeRef: 3, longitude: 4, positioningError: 0x1f }
const TYPES = { ascii: 2, long: 4, rational: 5, srational: 10, ifd: 13 }

// { latitude, longitude, accuracy? } ou null. Ne lève jamais d'erreur.
export async function readGpsPosition(file) {
  try {
    const buffer = await file.slice(0, MAX_BYTES).arrayBuffer()
    return gpsFromJpeg(new DataView(buffer))
  } catch {
    return null
  }
}

export function gpsFromJpeg(view) {
  if (view.byteLength < 4 || view.getUint16(0) !== 0xffd8) return null

  let offset = 2
  for (let segments = 0; segments < MAX_SEGMENTS && offset + 4 <= view.byteLength; segments++) {
    if (view.getUint8(offset) !== 0xff) return null
    const marker = view.getUint8(offset + 1)
    if (marker === 0xda || marker === 0xd9) return null // début de l'image : plus de métadonnées
    if (marker === 0xff) { offset += 1; continue } // octet de remplissage
    if (marker === 0x01 || (marker >= 0xd0 && marker <= 0xd7)) { offset += 2; continue } // sans longueur

    const length = view.getUint16(offset + 2)
    const start = offset + 4
    const end = offset + 2 + length
    if (length < 2 || end > view.byteLength) return null

    if (marker === 0xe1 && end - start > 14 && text(view, start, 6) === "Exif\0\0") {
      const position = gpsFromTiff(new DataView(view.buffer, view.byteOffset + start + 6, end - start - 6))
      if (position) return position
    }
    offset = end
  }
  return null
}

// La même photo, sans sa position, pour la reprendre dans le champ photo de la visite : valeurs
// GPS remises à zéro (fractions 0/1), XMP retiré, le reste intact (dont l'orientation). null si le
// fichier n'est pas un JPEG lisible ou dépasse MAX_COPY : la personne la choisit alors elle-même.
export const MAX_COPY = 50 * 1024 * 1024
export async function withoutGps(file) {
  try {
    if (file.size > MAX_COPY) return null
    const bytes = jpegWithoutGps(new Uint8Array(await file.arrayBuffer()))
    return bytes && new File([ bytes ], file.name, { type: "image/jpeg", lastModified: file.lastModified })
  } catch {
    return null
  }
}

export function jpegWithoutGps(bytes) {
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength)
  if (view.byteLength < 4 || view.getUint16(0) !== 0xffd8) return null

  const parts = [ bytes.subarray(0, 2) ]
  let offset = 2
  for (let segments = 0; segments < MAX_SEGMENTS && offset + 2 <= view.byteLength; segments++) {
    if (view.getUint8(offset) !== 0xff) return null
    const marker = view.getUint8(offset + 1)
    if (marker === 0xda || marker === 0xd9) {
      parts.push(bytes.subarray(offset)) // l'image elle-même, telle quelle
      return concat(parts)
    }
    if (marker === 0xff) { parts.push(bytes.subarray(offset, offset + 1)); offset += 1; continue }
    if (marker === 0x01 || (marker >= 0xd0 && marker <= 0xd7)) { parts.push(bytes.subarray(offset, offset + 2)); offset += 2; continue }
    if (offset + 4 > view.byteLength) return null

    const length = view.getUint16(offset + 2)
    const start = offset + 4
    const end = offset + 2 + length
    if (length < 2 || end > view.byteLength) return null

    if (marker === 0xe1 && end - start >= 6 && text(view, start, 6) === "Exif\0\0") {
      const copy = bytes.slice(offset, end)
      if (end - start > 14) clearGps(new DataView(copy.buffer, 10, copy.byteLength - 10))
      parts.push(copy)
    } else if (marker !== 0xe1) { // les autres APP1 (XMP, qui peut aussi dire où) sont retirés
      parts.push(bytes.subarray(offset, end))
    }
    offset = end
  }
  return null
}

const SIZES = { 1: 1, 2: 1, 3: 2, 4: 4, 5: 8, 6: 1, 7: 1, 8: 2, 9: 4, 10: 8, 11: 4, 12: 8 }

function clearGps(tiff) {
  if (tiff.byteLength < 8) return
  const order = tiff.getUint16(0)
  const little = order === 0x4949 ? true : order === 0x4d4d ? false : null
  if (little === null || tiff.getUint16(2, little) !== 42) return

  const pointer = entries(tiff, tiff.getUint32(4, little), little).get(TAGS.gpsPointer)
  if (!pointer || ![ TYPES.long, TYPES.ifd ].includes(pointer.type)) return
  const ifd = tiff.getUint32(pointer.at, little)
  if (ifd < 8 || ifd + 2 > tiff.byteLength) return
  const count = tiff.getUint16(ifd, little)
  if (count > MAX_ENTRIES || ifd + 2 + count * 12 > tiff.byteLength) return

  for (let index = 0; index < count; index++) {
    const entry = ifd + 2 + index * 12
    const type = tiff.getUint16(entry + 2, little)
    const total = (SIZES[type] ?? 1) * tiff.getUint32(entry + 4, little)
    const at = total <= 4 ? entry + 8 : tiff.getUint32(entry + 8, little)
    const size = total <= 4 ? 4 : total
    if (at < 8 || at + size > tiff.byteLength) continue

    for (let byte = 0; byte < size; byte++) tiff.setUint8(at + byte, 0)
    if (type === TYPES.rational || type === TYPES.srational) {
      for (let fraction = at; fraction + 8 <= at + size; fraction += 8) tiff.setUint32(fraction + 4, 1, little)
    }
  }
}

function concat(parts) {
  const result = new Uint8Array(parts.reduce((total, part) => total + part.byteLength, 0))
  let offset = 0
  for (const part of parts) { result.set(part, offset); offset += part.byteLength }
  return result
}

function gpsFromTiff(tiff) {
  if (tiff.byteLength < 8) return null
  const order = tiff.getUint16(0)
  const little = order === 0x4949 ? true : order === 0x4d4d ? false : null
  if (little === null || tiff.getUint16(2, little) !== 42) return null

  const pointer = entries(tiff, tiff.getUint32(4, little), little).get(TAGS.gpsPointer)
  if (!pointer || ![ TYPES.long, TYPES.ifd ].includes(pointer.type) || pointer.count !== 1) return null

  const gps = entries(tiff, tiff.getUint32(pointer.at, little), little)
  const latitude = coordinate(tiff, gps.get(TAGS.latitude), reference(tiff, gps.get(TAGS.latitudeRef)), "N", "S", little)
  const longitude = coordinate(tiff, gps.get(TAGS.longitude), reference(tiff, gps.get(TAGS.longitudeRef)), "E", "W", little)
  if (latitude === null || longitude === null) return null
  if (Math.abs(latitude) > 90 || Math.abs(longitude) > 180) return null
  if (latitude === 0 && longitude === 0) return null // valeur des appareils qui n'ont pas de position

  const position = { latitude, longitude }
  const error = rationals(tiff, gps.get(TAGS.positioningError), 1, little)?.[0]
  if (Number.isFinite(error) && error >= 0) position.accuracy = error
  return position
}

// Les entrées d'un répertoire (IFD), par étiquette : type, nombre de valeurs et décalage de la
// valeur (dans l'entrée si elle tient sur 4 octets, ailleurs sinon : à lire avec valueOffset).
function entries(tiff, offset, little) {
  const found = new Map()
  if (offset < 8 || offset + 2 > tiff.byteLength) return found

  const count = tiff.getUint16(offset, little)
  if (count > MAX_ENTRIES || offset + 2 + count * 12 > tiff.byteLength) return found

  for (let index = 0; index < count; index++) {
    const entry = offset + 2 + index * 12
    const tag = tiff.getUint16(entry, little)
    if (!found.has(tag)) found.set(tag, { type: tiff.getUint16(entry + 2, little), count: tiff.getUint32(entry + 4, little), at: entry + 8 })
  }
  return found
}

function reference(tiff, entry) {
  if (!entry || entry.type !== TYPES.ascii || entry.count < 1 || entry.count > 4) return null
  return String.fromCharCode(tiff.getUint8(entry.at))
}

// Degrés, minutes, secondes ; négatif au sud et à l'ouest. null sans référence connue.
function coordinate(tiff, entry, ref, positive, negative, little) {
  const values = rationals(tiff, entry, 3, little)
  if (!values || ![ positive, negative ].includes(ref?.toUpperCase())) return null
  const [ degrees, minutes, seconds ] = values
  if (![ degrees, minutes, seconds ].every((value) => Number.isFinite(value) && value >= 0)) return null
  if (minutes >= 60 || seconds >= 60) return null

  const value = degrees + minutes / 60 + seconds / 3600
  return ref.toUpperCase() === negative ? -value : value
}

// count fractions (RATIONAL ou SRATIONAL), toujours hors de l'entrée (8 octets chacune).
function rationals(tiff, entry, count, little) {
  if (!entry || ![ TYPES.rational, TYPES.srational ].includes(entry.type) || entry.count !== count) return null
  const offset = tiff.getUint32(entry.at, little)
  if (offset < 8 || offset + count * 8 > tiff.byteLength) return null

  const signed = entry.type === TYPES.srational
  return Array.from({ length: count }, (_, index) => {
    const at = offset + index * 8
    const numerator = signed ? tiff.getInt32(at, little) : tiff.getUint32(at, little)
    const denominator = signed ? tiff.getInt32(at + 4, little) : tiff.getUint32(at + 4, little)
    return denominator === 0 ? NaN : numerator / denominator
  })
}

function text(view, start, length) {
  let value = ""
  for (let index = 0; index < length; index++) value += String.fromCharCode(view.getUint8(start + index))
  return value
}
