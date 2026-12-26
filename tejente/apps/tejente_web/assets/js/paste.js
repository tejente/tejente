// The public paste page of a requested secret (ADR-104). Its own bundle, with no LiveView. The network and the
// token go in the body of a post, and so do the PIN and the text: nothing of them in an address.
import {MAX_BYTES, byteLength} from "./secret_crypto.js"
import {answerReader, paragraph, poster} from "./secret_page.js"

const root = document.getElementById("paste")
const post = poster()
const answerOf = answerReader(root)
const stop = (text, kind = "cj-warn") => root.replaceChildren(paragraph(text, kind))

// `#<network>.<token>`; anything else is not a paste link.
const parse = hash => {
  const match = /^#?([a-z0-9][a-z0-9-]{0,62})\.([A-Za-z0-9_-]{43})$/.exec(hash)
  return match && {network: match[1], token: match[2]}
}

async function start() {
  const request = parse(window.location.hash)
  if (!request) return stop(root.dataset.incomplete)

  const opened = await post("/s/paste/open", request)
  if (!opened.ok) return stop((await answerOf(opened)).message)

  // rendered and escaped by the server
  root.innerHTML = await opened.text()

  const find = selector => root.querySelector(selector)
  const message = find("[data-role=message]")
  const say = text => {
    message.textContent = text
    message.hidden = false
  }

  const sendPin = find("[data-action=send-pin]")
  if (sendPin) {
    sendPin.addEventListener("click", async () => {
      sendPin.disabled = true
      try {
        say((await answerOf(await post("/s/paste/pin", request))).message)
      } catch (_error) {
        say(root.dataset.failed)
      }
      sendPin.disabled = false
    })
  }

  const submit = find("[data-action=submit]")
  submit.addEventListener("click", async () => {
    const text = find("#secret-value")
    const pin = find("#secret-pin")
    if (!text.value) return say(root.dataset.empty)
    if (byteLength(text.value) > MAX_BYTES) return say(root.dataset.tooBig)

    submit.disabled = true
    const body = {...request, secret_value: text.value}
    if (pin) body.pin = pin.value

    let response, answer
    try {
      response = await post("/s/paste/submit", body)
      answer = await answerOf(response)
    } catch (_error) {
      submit.disabled = false
      return say(root.dataset.failed)
    }

    // what was typed stays unless it was stored or the link is dead
    if (response.status === 404) return stop(answer.message)
    if (!response.ok) {
      submit.disabled = false
      return say(answer.message)
    }

    text.value = ""
    // the link is spent: it does not need to stay in the address bar
    window.history.replaceState(null, "", window.location.pathname)
    stop(answer.message, "cj-info")
  })
}

// another link pasted in the same tab
window.addEventListener("hashchange", () => window.location.reload())

start().catch(() => stop(root.dataset.failed))
