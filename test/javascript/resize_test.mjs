// Lancer : node --test test/javascript/resize_test.mjs (Node 20 ou plus, aucune dépendance).
// Seule la logique pure est testée ici ; la réduction elle-même (canvas, orientation, DataTransfer)
// demande un vrai navigateur : voir test/javascript/browser/README.md.
import test from "node:test"
import assert from "node:assert/strict"
import { fitWithin, halvingSteps, imageInfo, isHeic, reducedName, tooManyPixels, worthReducing } from "../../app/javascript/photos/resize.js"

const file = (name, type, size) => ({ name, type, size })

test("fitWithin réduit le plus grand côté et garde les proportions", () => {
  assert.deepEqual(fitWithin(4000, 3000, 2560), { width: 2560, height: 1920 })
  assert.deepEqual(fitWithin(3000, 4000, 2560), { width: 1920, height: 2560 })
  assert.deepEqual(fitWithin(8000, 6000, 2560), { width: 2560, height: 1920 })
})

test("fitWithin ne grandit jamais une image", () => {
  assert.deepEqual(fitWithin(2560, 1000, 2560), { width: 2560, height: 1000 })
  assert.deepEqual(fitWithin(800, 600, 2560), { width: 800, height: 600 })
  assert.equal(fitWithin(0, 0, 2560), null)
})

test("fitWithin garde un côté d'au moins un pixel", () => {
  assert.deepEqual(fitWithin(20000, 1, 2560), { width: 2560, height: 1 })
})

test("le plus grand côté réduit reste au moins celui du serveur (2048)", () => {
  const { width } = fitWithin(4000, 3000, 2560)
  assert.ok(width >= 2048)
})

test("halvingSteps réduit par moitiés, jusqu'à la taille voulue", () => {
  assert.deepEqual(halvingSteps(8000, 6000, { width: 2560, height: 1920 }), [
    { width: 4000, height: 3000 }, { width: 2560, height: 1920 }
  ])
  assert.deepEqual(halvingSteps(4000, 3000, { width: 2560, height: 1920 }), [{ width: 2560, height: 1920 }])
  assert.deepEqual(halvingSteps(800, 600, { width: 800, height: 600 }), [{ width: 800, height: 600 }])
})

test("HEIC reconnu par le nom ou par le type", () => {
  assert.ok(isHeic(file("IMG_1.HEIC", "", 1)))
  assert.ok(isHeic(file("IMG_1.heif", "", 1)))
  assert.ok(isHeic(file("x", "image/heic", 1)))
  assert.ok(!isHeic(file("x.jpg", "image/jpeg", 1)))
})

test("worthReducing : les grosses photos et le HEIC, jamais les WebP", () => {
  assert.ok(worthReducing(file("a.jpg", "image/jpeg", 6_000_000)))
  assert.ok(worthReducing(file("a.png", "image/png", 6_000_000)))
  assert.ok(worthReducing(file("a.heic", "", 200_000)))
  assert.ok(!worthReducing(file("a.jpg", "image/jpeg", 300_000)))
  assert.ok(!worthReducing(file("a.webp", "image/webp", 6_000_000)))
})

const limits = { jpeg: 65_000_000, progressive: 25_000_000, other: 25_000_000 }

test("worthReducing : toute image au-delà de la limite de pixels, même légère, même WebP", () => {
  assert.ok(worthReducing(file("a.jpg", "image/jpeg", 500_000), { format: "jpeg", width: 13_001, height: 5000 }, limits))
  assert.ok(!worthReducing(file("a.jpg", "image/jpeg", 500_000), { format: "jpeg", width: 13_000, height: 5000 }, limits))
  assert.ok(worthReducing(file("a.webp", "image/webp", 500_000), { format: "webp", width: 6000, height: 5000 }, limits))
  assert.ok(!worthReducing(file("a.webp", "image/webp", 6_000_000), { format: "webp", width: 5000, height: 5000 }, limits))
})

test("tooManyPixels : limite du JPEG ou des autres formats, rien sans dimensions", () => {
  assert.ok(tooManyPixels({ format: "jpeg", width: 9248, height: 7029 }, limits))
  assert.ok(!tooManyPixels({ format: "jpeg", width: 9248, height: 6936 }, limits), "capteur de 64 mégapixels")
  assert.ok(tooManyPixels({ format: "jpeg", progressive: true, width: 5001, height: 5000 }, limits))
  assert.ok(!tooManyPixels({ format: "jpeg", progressive: true, width: 5712, height: 4284 }, limits), "capteur de 24 mégapixels")
  assert.ok(tooManyPixels({ format: "png", width: 5001, height: 5000 }, limits))
  assert.ok(!tooManyPixels(null, limits))
  assert.ok(!tooManyPixels({ format: "jpeg", width: 20_000, height: 20_000 }, null))
})

const bytes = (...parts) => Uint8Array.from(parts.flatMap((part) => (typeof part === "string" ? Array.from(part, (c) => c.charCodeAt(0)) : part)))
const big16 = (value) => [value >> 8, value & 0xFF]
const little = (value, length) => Array.from({ length }, (_, index) => (value >> (8 * index)) & 0xFF)

test("imageInfo : JPEG, après les segments EXIF, sans se tromper de marqueur", () => {
  const exif = [0xFF, 0xE1, ...big16(2 + 300), ...new Array(300).fill(0xC0)] // des octets 0xC0 dans un segment
  const huffman = [0xFF, 0xC4, ...big16(4), 0, 0]
  const sof = (marker) => [0xFF, marker, ...big16(17), 8, ...big16(6144), ...big16(8192), 3, ...new Array(9).fill(0)]
  assert.deepEqual(imageInfo(bytes([0xFF, 0xD8], exif, huffman, sof(0xC0))), { format: "jpeg", width: 8192, height: 6144 })
  assert.deepEqual(imageInfo(bytes([0xFF, 0xD8], [0xFF, 0xFF], sof(0xC2))), { format: "jpeg", width: 8192, height: 6144, progressive: true }, "progressif, octet de remplissage")
  assert.equal(imageInfo(bytes([0xFF, 0xD8], exif)), null, "SOF au-delà des octets lus")
  assert.equal(imageInfo(bytes([0xFF, 0xD8], [0xFF, 0xDA, 0, 4, 0, 0], sof(0xC0))), null)
})

test("imageInfo : PNG et les trois sortes de WebP", () => {
  assert.deepEqual(imageInfo(bytes("\x89PNG\r\n\x1A\n", [0, 0, 0, 13], "IHDR", [0, 0, ...big16(5001)], [0, 0, ...big16(5000)], new Array(5).fill(0))), { format: "png", width: 5001, height: 5000 })
  const riff = (chunk, body) => bytes("RIFF", [0, 0, 0, 0], "WEBP", chunk, [0, 0, 0, 0], body)
  assert.deepEqual(imageInfo(riff("VP8X", [0, 0, 0, 0, ...little(6000 - 1, 3), ...little(5000 - 1, 3)])), { format: "webp", width: 6000, height: 5000 })
  const lossless = (4000 - 1) | ((3000 - 1) << 14)
  assert.deepEqual(imageInfo(riff("VP8L", [0x2F, ...little(lossless, 4)])), { format: "webp", width: 4000, height: 3000 })
  assert.deepEqual(imageInfo(riff("VP8 ", [0, 0, 0, 0x9D, 0x01, 0x2A, ...little(6000, 2), ...little(5000, 2)])), { format: "webp", width: 6000, height: 5000 })
})

test("imageInfo : rien pour un autre format", () => {
  assert.equal(imageInfo(bytes("GIF89a", [1, 0, 1, 0])), null)
  assert.equal(imageInfo(bytes("\0\0\0\x18ftypheic")), null)
  assert.equal(imageInfo(new Uint8Array(0)), null)
})

test("reducedName change l'extension", () => {
  assert.equal(reducedName("IMG_1.HEIC"), "IMG_1.jpg")
  assert.equal(reducedName("a.b.png"), "a.b.jpg")
  assert.equal(reducedName("sans-extension"), "sans-extension.jpg")
  assert.equal(reducedName(".png"), "photo.jpg")
})
