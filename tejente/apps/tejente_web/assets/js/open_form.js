// The public page of an open link of a form (ADR-153). Its own bundle, with no LiveView. The network and the
// token are read from after `#` and go in the body of a post, as does what was written: nothing of them in an
// address. What was written is never taken off the page unless the server received it.
import {answerReader, poster} from "./secret_page.js"

const root = document.getElementById("open-form")
const message = document.getElementById("open-form-message")
const post = poster()
const answerOf = answerReader(root)

// announced by its role; it takes the focus unless a wrong field keeps it
const say = (text, focus = true) => {
  message.textContent = text
  message.hidden = !text
  if (text && focus) message.focus()
}

// `#<network>.<token>`; anything else is not a link to a form.
const parse = hash => {
  const match = /^#?([a-z0-9][a-z0-9-]{0,62})\.([A-Za-z0-9_-]{43})$/.exec(hash)
  return match && {network: match[1], token: match[2]}
}

// what is written, by field key: the controls are named `form_data[<key>]`
const written = form => {
  const data = {}
  const body = {}
  for (const [name, value] of new FormData(form)) {
    const field = /^form_data\[(.*)\]$/.exec(name)
    if (field) data[field[1]] = value
    else body[name] = value
  }
  return {...body, form_data: data}
}

// the pieces are rendered and escaped by the server
const show = (request, html, focus) => {
  root.innerHTML = html
  const form = root.querySelector("form")
  if (form) bind(request, form)
  const again = root.querySelector("#form-again")
  if (again) again.addEventListener("click", () => window.location.reload())
  const target = focus && document.getElementById(focus)
  if (target) target.focus()
}

const bind = (request, form) => {
  const button = form.querySelector("button[type=submit]")
  form.addEventListener("submit", async event => {
    event.preventDefault()
    button.disabled = true
    say("")

    let response, answer
    try {
      response = await post("/f/send", {...request, ...written(form)})
      answer = await answerOf(response)
    } catch (_error) {
      button.disabled = false
      return say(root.dataset.failed)
    }

    if (response.ok) return show(request, answer.html, "form-received")

    // a form that changed or a field that is wrong comes drawn again, with what was written
    if (answer.html) show(request, answer.html, answer.focus)
    else button.disabled = false
    say(answer.message, !(answer.html && answer.focus))
  })
}

// before there is a form: nothing was written yet
const fail = text => {
  const loading = root.querySelector("[data-loading]")
  if (loading) loading.remove()
  say(text)
}

async function start() {
  const request = parse(window.location.hash)
  if (!request) return fail(root.dataset.incomplete)

  const opened = await post("/f/open", request)
  if (!opened.ok) return fail((await answerOf(opened)).message)
  show(request, await opened.text())
}

// another link pasted in the same tab
window.addEventListener("hashchange", () => window.location.reload())

start().catch(() => fail(root.dataset.failed))
