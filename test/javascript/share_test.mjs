// Lancer : node --test test/javascript/share_test.mjs (Node 20 ou plus, aucune dépendance).
// Partage (app/javascript/share/share.js) : partage du téléphone et copie du lien, avec de faux navigateurs.
import test from "node:test"
import assert from "node:assert/strict"
import { canShare, copyText, shareData } from "../../app/javascript/share/share.js"

const abort = () => Object.assign(new Error("annulé"), { name: "AbortError" })

test("le partage du téléphone n'est proposé que si le navigateur l'a", () => {
  assert.equal(canShare({ share() {} }), true)
  assert.equal(canShare({}), false)
  assert.equal(canShare(undefined), false)
})

test("partager envoie titre, texte et lien ; refuser n'est pas une erreur", async () => {
  const sent = []
  assert.equal(await shareData({ share: async (data) => sent.push(data) }, { title: "t", text: "x", url: "https://k-fe.fr" }), "shared")
  assert.deepEqual(sent, [ { title: "t", text: "x", url: "https://k-fe.fr" } ])
  assert.equal(await shareData({ share: async () => { throw abort() } }, {}), "cancelled")
  assert.equal(await shareData({ share: async () => { throw new Error("non") } }, {}), "failed")
})

test("copier : presse-papiers du navigateur", async () => {
  const written = []
  assert.equal(await copyText("https://k-fe.fr", { clipboard: { writeText: async (text) => written.push(text) } }), true)
  assert.deepEqual(written, [ "https://k-fe.fr" ])
})

test("copier : repli sur la sélection du champ si le presse-papiers manque ou refuse", async () => {
  const calls = []
  const field = { focus: () => calls.push("focus"), select: () => calls.push("select") }
  const doc = { execCommand: (command) => { calls.push(command); return true } }
  assert.equal(await copyText("x", { clipboard: undefined, field, doc }), true)
  assert.deepEqual(calls, [ "focus", "select", "copy" ])

  calls.length = 0
  assert.equal(await copyText("x", { clipboard: { writeText: async () => { throw new Error("refusé") } }, field, doc }), true)
  assert.deepEqual(calls, [ "focus", "select", "copy" ])
})

test("copier : échec si rien ne marche", async () => {
  assert.equal(await copyText("x", { clipboard: undefined, field: null, doc: null }), false)
  const field = { focus() {}, select() {} }
  assert.equal(await copyText("x", { field, doc: { execCommand: () => false } }), false)
  assert.equal(await copyText("x", { field, doc: { execCommand: () => { throw new Error("non") } } }), false)
})
