// Lancer : node --test test/javascript/position_test.mjs (Node 20 ou plus, aucune dépendance).
// Position du navigateur et distances (app/javascript/places/position.js), avec une fausse géolocalisation.
import test from "node:test"
import assert from "node:assert/strict"
import { currentPosition, distanceInMeters, distanceText, positionKey, positionParams, roundedPosition, validPosition } from "../../app/javascript/places/position.js"

// Des minuteries que le test déclenche lui-même.
function fakeTimers() {
  const pending = new Map()
  let next = 0
  return {
    pending,
    setTimeout(callback, delay) { pending.set(++next, { callback, delay }); return next },
    clearTimeout(id) { pending.delete(id) },
    fire() { for (const [ id, { callback } ] of pending) { pending.delete(id); callback() } }
  }
}

const reason = (promise) => promise.then(() => "résolu", (error) => error.reason)

test("position donnée : latitude, longitude et précision ; options envoyées au navigateur", async () => {
  let received
  const geolocation = { getCurrentPosition(success, _failure, options) { received = options; success({ coords: { latitude: 45.75, longitude: 4.83, accuracy: 18 } }) } }
  const timers = fakeTimers()
  assert.deepEqual(await currentPosition(geolocation, { timers }), { latitude: 45.75, longitude: 4.83, accuracy: 18 })
  assert.equal(received.enableHighAccuracy, true)
  assert.ok(received.timeout > 0)
  assert.equal(timers.pending.size, 0, "délai de secours non annulé")
})

test("refus, position introuvable, délai dépassé : un motif chacun", async () => {
  for (const [ code, expected ] of [ [ 1, "denied" ], [ 2, "unavailable" ], [ 3, "timeout" ], [ 99, "unavailable" ] ]) {
    const geolocation = { getCurrentPosition(_success, failure) { failure({ code }) } }
    assert.equal(await reason(currentPosition(geolocation, { timers: fakeTimers() })), expected)
  }
})

test("sans géolocalisation, ou si elle lève une erreur", async () => {
  assert.equal(await reason(currentPosition(undefined)), "unsupported")
  assert.equal(await reason(currentPosition({})), "unsupported")
  const throwing = { getCurrentPosition() { throw new Error("contexte non sécurisé") } }
  assert.equal(await reason(currentPosition(throwing, { timers: fakeTimers() })), "unavailable")
})

test("demande fermée sans réponse : le délai de secours la termine, une réponse tardive est ignorée", async () => {
  let late
  const geolocation = { getCurrentPosition(success) { late = success } }
  const timers = fakeTimers()
  const result = reason(currentPosition(geolocation, { timers, giveUpAfter: 45000 }))
  assert.equal([ ...timers.pending.values() ][0].delay, 45000)
  timers.fire()
  assert.equal(await result, "timeout")
  late({ coords: { latitude: 1, longitude: 2, accuracy: 3 } }) // sans effet
})

test("coordonnées absurdes du navigateur : position introuvable", async () => {
  for (const coords of [ { latitude: NaN, longitude: 4 }, { latitude: 95, longitude: 4 }, { latitude: 45, longitude: -181 }, undefined ]) {
    const geolocation = { getCurrentPosition(success) { success({ coords }) } }
    assert.equal(await reason(currentPosition(geolocation, { timers: fakeTimers() })), "unavailable")
  }
  assert.ok(validPosition({ latitude: -90, longitude: 180 }))
  assert.ok(!validPosition(null))
})

test("ce qui part vers l'application : arrondi à 4 décimales, précision en mètres entiers", () => {
  assert.equal(positionParams({ latitude: 45.757849, longitude: -4.832055, accuracy: 17.2 }).toString(), "latitude=45.7578&longitude=-4.8321&accuracy=18")
  assert.equal(positionParams({ latitude: 45.7, longitude: 4.8 }).toString(), "latitude=45.7000&longitude=4.8000")
  assert.equal(positionParams({ latitude: 45.7, longitude: 4.8, accuracy: NaN }).toString(), "latitude=45.7000&longitude=4.8000")
})

test("distances : comme le serveur, arrondies aux 10 mètres", () => {
  const here = { latitude: 45.7578, longitude: 4.832 }
  const north = (meters) => ({ latitude: here.latitude + meters / (6371000 * Math.PI / 180), longitude: here.longitude })
  assert.ok(Math.abs(distanceInMeters(here, north(120)) - 120) < 0.01)
  assert.equal(distanceInMeters(here, here), 0)
  const messages = { distance: "à {distance} m", veryClose: "à moins de 10 m" }
  assert.equal(distanceText(4, messages), "à moins de 10 m")
  assert.equal(distanceText(126, messages), "à 130 m")
  assert.equal(distanceText(243, messages), "à 240 m")
})

test("précision bornée : une position très vague reste un nombre que le serveur lit (422, pas 400)", () => {
  assert.equal(positionParams({ latitude: 45.7, longitude: 4.8, accuracy: 25_000_000 }).get("accuracy"), "99999")
  assert.equal(positionParams({ latitude: 45.7, longitude: 4.8, accuracy: Infinity }).get("accuracy"), null)
  assert.equal(positionParams({ latitude: 45.7, longitude: 4.8, accuracy: -3 }).get("accuracy"), null)
  assert.match(positionParams({ latitude: 45.7, longitude: 4.8, accuracy: 1e300 }).get("accuracy"), /^\d{1,7}$/)
})

test("position arrondie, la même pour l'application et pour Google ; même endroit, même clé", () => {
  assert.deepEqual(roundedPosition({ latitude: 45.757849, longitude: -4.8320449, accuracy: 10.2 }), { latitude: 45.7578, longitude: -4.832, accuracy: 11 })
  assert.deepEqual(roundedPosition({ latitude: 45.7, longitude: 4.8 }), { latitude: 45.7, longitude: 4.8 })
  assert.equal(positionKey({ latitude: 45.757849, longitude: 4.83204 }), positionKey({ latitude: 45.75781, longitude: 4.83196 }))
  assert.notEqual(positionKey({ latitude: 45.7578, longitude: 4.832 }), positionKey({ latitude: 45.7579, longitude: 4.832 }))
})
