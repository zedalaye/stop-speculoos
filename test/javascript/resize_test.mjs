// Lancer : node --test test/javascript/resize_test.mjs (Node 20 ou plus, aucune dépendance).
// Seule la logique pure est testée ici ; la réduction elle-même (canvas, orientation, DataTransfer)
// demande un vrai navigateur : voir test/javascript/browser/README.md.
import test from "node:test"
import assert from "node:assert/strict"
import { fitWithin, halvingSteps, isHeic, reducedName, worthReducing } from "../../app/javascript/photos/resize.js"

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

test("reducedName change l'extension", () => {
  assert.equal(reducedName("IMG_1.HEIC"), "IMG_1.jpg")
  assert.equal(reducedName("a.b.png"), "a.b.jpg")
  assert.equal(reducedName("sans-extension"), "sans-extension.jpg")
  assert.equal(reducedName(".png"), "photo.jpg")
})
