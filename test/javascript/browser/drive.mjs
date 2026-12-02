// Ouvre la page d'essai dans un Chromium sans interface (protocole DevTools, WebSocket de Node)
// et affiche le résultat. Usage : node drive.mjs NAVIGATEUR URL PROFIL
import { spawn } from "node:child_process"

const [browser, url, profile] = process.argv.slice(2)
const port = 9300 + Math.floor(Math.random() * 500)
const child = spawn(browser, ["--headless=new", "--no-sandbox", "--disable-gpu", `--user-data-dir=${profile}`,
  `--remote-debugging-port=${port}`, "about:blank"], { stdio: "ignore" })
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms))

async function target() {
  for (let i = 0; i < 100; i++) {
    try {
      const pages = await (await fetch(`http://127.0.0.1:${port}/json`)).json()
      const page = pages.find((entry) => entry.type === "page")
      if (page) return page.webSocketDebuggerUrl
    } catch { /* pas encore prêt */ }
    await sleep(200)
  }
  throw new Error("navigateur injoignable")
}

let code = 1
try {
  const socket = new WebSocket(await target())
  await new Promise((resolve) => socket.addEventListener("open", resolve))
  let id = 0
  const pending = new Map()
  socket.addEventListener("message", ({ data }) => {
    const message = JSON.parse(data)
    if (message.id && pending.has(message.id)) pending.get(message.id)(message)
    if (message.method === "Runtime.exceptionThrown") console.error(JSON.stringify(message.params.exceptionDetails.exception?.description))
  })
  const send = (method, params = {}) => new Promise((resolve) => { pending.set(++id, resolve); socket.send(JSON.stringify({ id, method, params })) })

  await send("Runtime.enable")
  await send("Page.navigate", { url })
  for (let i = 0; i < 600; i++) {
    await sleep(500)
    const { result } = await send("Runtime.evaluate", { expression: "document.getElementById('out')?.textContent ?? ''" })
    const text = result?.result?.value ?? ""
    if (text.endsWith("FINI")) {
      console.log(text.replace(/\nFINI$/, ""))
      code = text.includes("FAIL") ? 1 : 0
      break
    }
  }
} finally {
  child.kill()
}
process.exit(code)
