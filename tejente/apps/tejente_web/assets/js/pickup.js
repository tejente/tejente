// The public pickup of a one-time secret (ADR-103). Its own bundle, with no LiveView: nothing here may send
// the address of the page. The network and the token go in the body of a post; the key never leaves.
import {decryptSecret, parseFragment} from "./secret_crypto.js"

const root = document.getElementById("pickup")
const csrf = document.querySelector("meta[name='csrf-token']").getAttribute("content")

const paragraph = (text, kind) => {
  const element = document.createElement("p")
  element.className = `cj-notice ${kind}`
  element.setAttribute("role", "alert")
  element.textContent = text
  return element
}

const stop = text => root.replaceChildren(paragraph(text, "cj-warn"))

const post = (path, body) =>
  fetch(path, {
    method: "POST",
    credentials: "same-origin",
    cache: "no-store",
    referrerPolicy: "no-referrer",
    headers: {"content-type": "application/json", "x-csrf-token": csrf},
    body: JSON.stringify(body)
  })

// What the server answered. A 403 that is not one of ours is a CSRF token that went stale: it says nothing
// about the link.
const answerOf = async response => {
  const answer = await response.json().catch(error => {
    if (response.status === 403) return {}
    throw error
  })
  if (response.status === 403 && answer.error !== "invalid_pin") {
    return {message: root.dataset.stale}
  }
  return answer
}

async function start() {
  const link = parseFragment(window.location.hash)
  if (!link) return stop(root.dataset.incomplete)
  if (!window.crypto || !window.crypto.subtle) return stop(root.dataset.noCrypto)

  const request = {network: link.network, token: link.token}
  const opened = await post("/s/open", request)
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
        say((await answerOf(await post("/s/pin", request))).message)
      } catch (_error) {
        say(root.dataset.failed)
      }
      sendPin.disabled = false
    })
  }

  const reveal = find("[data-action=reveal]")
  reveal.addEventListener("click", async () => {
    reveal.disabled = true
    const pin = find("#secret-pin")

    let response, answer
    try {
      response = await post("/s/reveal", pin ? {...request, pin: pin.value} : request)
      answer = await answerOf(response)
    } catch (_error) {
      reveal.disabled = false
      return say(root.dataset.failed)
    }

    if (response.status === 404) return stop(answer.message)
    if (!response.ok) {
      reveal.disabled = false
      return say(answer.message)
    }

    let secret
    try {
      secret = await decryptSecret({...answer, key: link.key, network: link.network})
    } catch (_error) {
      return stop(root.dataset.broken)
    }

    // the link is spent: it does not need to stay in the address bar
    window.history.replaceState(null, "", window.location.pathname)
    message.hidden = true
    find("[data-role=before]").remove()
    if (sendPin) sendPin.closest(".cj-stack").remove()
    find("#secret-content").textContent = secret
    find("[data-role=result]").hidden = false

    const copy = find("[data-action=copy]")
    copy.addEventListener("click", () => {
      if (!navigator.clipboard) return
      navigator.clipboard.writeText(secret).then(() => {
        copy.textContent = root.dataset.copied
      })
    })
  })
}

// another link pasted in the same tab
window.addEventListener("hashchange", () => window.location.reload())

start().catch(() => stop(root.dataset.failed))
