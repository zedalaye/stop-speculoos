// Lancer : node --test test/javascript/exif_test.mjs (Node 20 ou plus, aucune dépendance).
// Position GPS lue dans une photo (app/javascript/photos/exif.js), sur des fichiers fabriqués ici.
import test from "node:test"
import assert from "node:assert/strict"
import { MAX_BYTES, gpsFromJpeg, jpegWithoutGps, readGpsPosition, withoutGps } from "../../app/javascript/photos/exif.js"

// Un fichier JPEG minimal : SOI, segments donnés, puis le début de l'image (SOS) et la fin.
function jpeg(...segments) {
  return new Uint8Array([ 0xff, 0xd8, ...segments.flat(), 0xff, 0xda, 0x00, 0x02, 0xff, 0xd9 ])
}

function segment(marker, payload) {
  const length = payload.length + 2
  return [ 0xff, marker, length >> 8, length & 0xff, ...payload ]
}

const ascii = (text) => Array.from(text, (char) => char.charCodeAt(0))

// Un bloc TIFF (EXIF) : IFD0 avec l'orientation et, si gps est donné, le pointeur vers l'IFD GPS.
// gps : { lat: [d, m, s], latRef, lng: [d, m, s], lngRef, error }. little : ordre des octets.
function tiff({ gps, little = true, orientation = 6, pointerType = 4 } = {}) {
  const bytes = []
  const u16 = (value) => little ? [ value & 0xff, value >> 8 ] : [ value >> 8, value & 0xff ]
  const u32 = (value) => little
    ? [ value & 0xff, (value >> 8) & 0xff, (value >> 16) & 0xff, (value >>> 24) & 0xff ]
    : [ (value >>> 24) & 0xff, (value >> 16) & 0xff, (value >> 8) & 0xff, value & 0xff ]

  const ifd0Entries = gps ? 2 : 1
  const ifd0 = 8
  const gpsIfd = ifd0 + 2 + ifd0Entries * 12 + 4
  const gpsEntries = gps ? 4 + (gps.error === undefined ? 0 : 1) : 0
  let data = gpsIfd + 2 + gpsEntries * 12 + 4
  const extra = []
  const rational = (values) => {
    const at = data
    values.forEach((value) => {
      const [ numerator, denominator ] = Array.isArray(value) ? value : [ Math.round(value * 10000), 10000 ]
      extra.push(...u32(numerator), ...u32(denominator))
    })
    data += values.length * 8
    return at
  }

  bytes.push(...(little ? [ 0x49, 0x49 ] : [ 0x4d, 0x4d ]), ...u16(42), ...u32(ifd0))
  bytes.push(...u16(ifd0Entries))
  bytes.push(...u16(0x0112), ...u16(3), ...u32(1), ...u16(orientation), 0, 0) // orientation
  if (gps) bytes.push(...u16(0x8825), ...u16(pointerType), ...u32(1), ...u32(gpsIfd))
  bytes.push(...u32(0))

  if (gps) {
    bytes.push(...u16(gpsEntries))
    const ref = (tag, letter) => bytes.push(...u16(tag), ...u16(2), ...u32(2), letter.charCodeAt(0), 0, 0, 0)
    const value = (tag, values) => bytes.push(...u16(tag), ...u16(5), ...u32(values.length), ...u32(rational(values)))
    ref(1, gps.latRef)
    value(2, gps.lat)
    ref(3, gps.lngRef)
    value(4, gps.lng)
    if (gps.error !== undefined) value(0x1f, [ gps.error ])
    bytes.push(...u32(0))
  }
  return [ ...bytes, ...extra ]
}

const exif = (options) => segment(0xe1, [ ...ascii("Exif\0\0"), ...tiff(options) ])
const jfif = segment(0xe0, [ ...ascii("JFIF\0"), 1, 1, 0, 0, 1, 0, 1, 0, 0 ])
const bellecour = { lat: [ 45, 45, 28.08 ], latRef: "N", lng: [ 4, 49, 55.2 ], lngRef: "E" }
const view = (bytes) => new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength)
const near = (actual, expected) => assert.ok(Math.abs(actual - expected) < 1e-6, `${actual} ≠ ${expected}`)

test("position d'une photo de téléphone, avec son orientation, après un segment JFIF", () => {
  const position = gpsFromJpeg(view(jpeg(jfif, exif({ gps: bellecour, orientation: 6 }))))
  near(position.latitude, 45 + 45 / 60 + 28.08 / 3600)
  near(position.longitude, 4 + 49 / 60 + 55.2 / 3600)
  assert.equal(position.accuracy, undefined)
})

test("ordre des octets Motorola, sud, ouest et précision", () => {
  const gps = { lat: [ 33, 52, 4.2 ], latRef: "S", lng: [ 151, 12, 36 ], lngRef: "W", error: 12.5 }
  const position = gpsFromJpeg(view(jpeg(exif({ gps, little: false }))))
  near(position.latitude, -(33 + 52 / 60 + 4.2 / 3600))
  near(position.longitude, -(151 + 12 / 60 + 36 / 3600))
  assert.equal(position.accuracy, 12.5)
})

test("pointeur GPS de type IFD accepté", () => {
  assert.ok(gpsFromJpeg(view(jpeg(exif({ gps: bellecour, pointerType: 13 })))))
})

test("photo sans GPS, avec seulement l'orientation : null", () => {
  for (const orientation of [ 1, 3, 6, 8 ]) assert.equal(gpsFromJpeg(view(jpeg(exif({ orientation })))), null)
  assert.equal(gpsFromJpeg(view(jpeg(jfif))), null)
})

test("position 0, 0 (appareil sans position) et valeurs impossibles : null", () => {
  const zero = { lat: [ 0, 0, 0 ], latRef: "N", lng: [ 0, 0, 0 ], lngRef: "E" }
  assert.equal(gpsFromJpeg(view(jpeg(exif({ gps: zero })))), null)
  for (const gps of [
    { ...bellecour, lat: [ 91, 0, 0 ] }, { ...bellecour, lng: [ 181, 0, 0 ] }, { ...bellecour, lat: [ 45, 60, 0 ] },
    { ...bellecour, latRef: "X" }, { ...bellecour, lat: [ [ 45, 0 ], [ 0, 1 ], [ 0, 1 ] ] }
  ]) assert.equal(gpsFromJpeg(view(jpeg(exif({ gps })))), null, JSON.stringify(gps))
})

test("PNG, WebP et fichiers quelconques : null", () => {
  const png = new Uint8Array([ 0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0, 0, 0, 0 ])
  const webp = new Uint8Array([ ...ascii("RIFF"), 4, 0, 0, 0, ...ascii("WEBPVP8 "), 0, 0, 0, 0 ])
  for (const bytes of [ png, webp, new Uint8Array([]), new Uint8Array([ 0xff ]), new Uint8Array(ascii("bonjour")) ]) {
    assert.equal(gpsFromJpeg(view(bytes)), null)
  }
})

test("segments tronqués ou trompeurs : null, sans erreur", () => {
  const good = jpeg(exif({ gps: bellecour }))
  for (let cut = 0; cut < good.length - 4; cut += 7) assert.equal(gpsFromJpeg(view(good.slice(0, cut))), null, `coupé à ${cut}`)

  // Longueur du segment au-delà du fichier, longueur nulle, marqueur absent.
  assert.equal(gpsFromJpeg(view(new Uint8Array([ 0xff, 0xd8, 0xff, 0xe1, 0xff, 0xff, 0 ]))), null)
  assert.equal(gpsFromJpeg(view(new Uint8Array([ 0xff, 0xd8, 0xff, 0xe1, 0x00, 0x00, 0xff, 0xd9 ]))), null)
  assert.equal(gpsFromJpeg(view(new Uint8Array([ 0xff, 0xd8, 0x12, 0x34, 0x00, 0x04 ]))), null)

  // Pointeurs hors du bloc : IFD0, IFD GPS, valeurs.
  const payload = (mutate) => {
    const bytes = tiff({ gps: bellecour })
    mutate(bytes)
    return view(jpeg(segment(0xe1, [ ...ascii("Exif\0\0"), ...bytes ])))
  }
  assert.equal(gpsFromJpeg(payload((bytes) => { bytes[4] = 0xff; bytes[5] = 0xff })), null)
  assert.equal(gpsFromJpeg(payload((bytes) => { bytes.splice(8 + 2 + 12 + 8, 4, 0xff, 0xff, 0, 0) })), null)
  assert.equal(gpsFromJpeg(payload((bytes) => { bytes.splice(8 + 2 + 24 + 4, 2, 0xff, 0xff) })), null) // 65535 entrées GPS
  assert.equal(gpsFromJpeg(payload((bytes) => { bytes[2] = 43 })), null) // pas du TIFF
})

test("beaucoup de segments vides : la lecture s'arrête", () => {
  const many = Array.from({ length: 200 }, () => segment(0xe2, [ 0 ]))
  assert.equal(gpsFromJpeg(view(jpeg(...many, exif({ gps: bellecour })))), null)
})

test("readGpsPosition ne lit que le début du fichier et ne lève jamais d'erreur", async () => {
  const head = jpeg(exif({ gps: bellecour }))
  let sliced = null
  const file = {
    slice(start, end) { sliced = [ start, end ]; return new Blob([ head ]) }
  }
  assert.ok(await readGpsPosition(file))
  assert.deepEqual(sliced, [ 0, MAX_BYTES ])

  assert.ok(await readGpsPosition(new File([ head, new Uint8Array(1024 * 1024) ], "photo.jpg", { type: "image/jpeg" })))
  assert.equal(await readGpsPosition(new File([ "texte" ], "notes.txt")), null)
  assert.equal(await readGpsPosition({ slice() { throw new Error("illisible") } }), null)
  assert.equal(await readGpsPosition(null), null)
})

// Fichiers écrits par une autre bibliothèque (Pillow), relus aussi par ImageMagick : test/fixtures/files.
test("vrais fichiers : JPEG avec GPS et orientation, JPEG, WebP et PNG sans GPS", async () => {
  const { readFile } = await import("node:fs/promises")
  const fixture = async (name, type) => new File([ await readFile(new URL(`../fixtures/files/${name}`, import.meta.url)) ], name, { type })

  const position = await readGpsPosition(await fixture("gps.jpg", "image/jpeg"))
  near(position.latitude, 45 + 45 / 60 + 28.08 / 3600)
  near(position.longitude, 4 + 49 / 60 + 55.2 / 3600)
  assert.equal(position.accuracy, 15)

  assert.equal(await readGpsPosition(await fixture("no_gps.jpg", "image/jpeg")), null)
  assert.equal(await readGpsPosition(await fixture("no_gps.webp", "image/webp")), null)
  assert.equal(await readGpsPosition(await fixture("cafe.png", "image/png")), null)
})

test("copie sans position : GPS à zéro, XMP retiré, orientation et image intactes", () => {
  const xmp = segment(0xe1, ascii("http://ns.adobe.com/xap/1.0/\0<x:xmpmeta exif:GPSLatitude='45,45.468N'/>"))
  const image = [ 0x12, 0x34, 0x56 ]
  const original = new Uint8Array([ ...jpeg(jfif, exif({ gps: { ...bellecour, error: 8 }, orientation: 6 }), xmp).slice(0, -6), 0xff, 0xda, 0x00, 0x02, ...image, 0xff, 0xd9 ])
  assert.ok(gpsFromJpeg(view(original)))

  const copy = jpegWithoutGps(original)
  assert.equal(gpsFromJpeg(view(copy)), null)
  const text = String.fromCharCode(...copy)
  assert.ok(!text.includes("GPSLatitude"), "XMP gardé")
  assert.ok(text.includes("JFIF"))
  assert.deepEqual([ ...copy.slice(-9) ], [ 0xff, 0xda, 0x00, 0x02, ...image, 0xff, 0xd9 ])
  assert.equal(copy.length, original.length - xmp.length)
  // L'orientation (IFD0) est au même endroit, inchangée : 6.
  const exifAt = 2 + jfif.length
  assert.deepEqual([ ...copy.slice(exifAt, exifAt + 40) ], [ ...original.slice(exifAt, exifAt + 40) ])
  assert.ok(gpsFromJpeg(view(original)), "original modifié")
})

test("copie sans position : sans GPS, inchangée ; illisible, null", () => {
  const plain = jpeg(jfif, exif({ orientation: 3 }))
  assert.deepEqual([ ...jpegWithoutGps(plain) ], [ ...plain ])
  assert.equal(jpegWithoutGps(new Uint8Array(ascii("pas un jpeg"))), null)
  assert.equal(jpegWithoutGps(new Uint8Array([ 0xff, 0xd8, 0xff, 0xe1, 0xff, 0xff ])), null)
  assert.equal(jpegWithoutGps(new Uint8Array([ 0xff, 0xd8, 0xff, 0xe0, 0x00, 0x04, 0, 0 ])), null, "sans image")
})

test("withoutGps sur un vrai fichier : même nom, JPEG, plus de position ; PNG : null", async () => {
  const { readFile } = await import("node:fs/promises")
  const bytes = await readFile(new URL("../fixtures/files/gps.jpg", import.meta.url))
  const copy = await withoutGps(new File([ bytes ], "tasse.jpg", { type: "image/jpeg" }))
  assert.equal(copy.name, "tasse.jpg")
  assert.equal(copy.type, "image/jpeg")
  assert.equal(copy.size, bytes.length)
  assert.equal(await readGpsPosition(copy), null)
  const png = await readFile(new URL("../fixtures/files/cafe.png", import.meta.url))
  assert.equal(await withoutGps(new File([ png ], "cafe.png", { type: "image/png" })), null)
  assert.equal(await withoutGps({ size: 60 * 1024 * 1024 }), null)
})
