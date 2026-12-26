// The public page of the link of a workflow mail (ADR-125). Its own bundle, with no LiveView. The token goes
// in the body of a post, never in an address, and nothing ends until the person presses the button.
import {answerReader, paragraph, poster} from "./secret_page.js"

const root = document.getElementById("unsubscribe")
const post = poster()
const answerOf = answerReader(root)
const stop = (text, kind = "cj-warn") => root.replaceChildren(paragraph(text, kind))

async function start() {
  const token = window.location.hash.slice(1)
  if (!/^[A-Za-z0-9._-]{1,1000}$/.test(token)) return stop(root.dataset.incomplete)

  const opened = await post("/unsubscribe/open", {token})
  const view = await answerOf(opened)
  if (!opened.ok) return stop(view.message)

  const question = document.createElement("p")
  question.textContent = view.question

  const button = document.createElement("button")
  button.type = "button"
  button.className = "cj-btn"
  button.textContent = root.dataset.confirm

  const actions = document.createElement("div")
  actions.className = "cj-actions"
  actions.append(button)

  const message = paragraph("", "cj-warn")
  message.hidden = true
  root.replaceChildren(question, actions, message)

  const say = text => {
    message.textContent = text
    message.hidden = false
    button.disabled = false
  }

  button.addEventListener("click", async () => {
    button.disabled = true

    let response, answer
    try {
      response = await post("/unsubscribe/confirm", {token})
      answer = await answerOf(response)
    } catch (_error) {
      return say(root.dataset.failed)
    }

    if (response.status === 404) return stop(answer.message)
    if (!response.ok) return say(answer.message || root.dataset.failed)

    // the link is spent: it does not need to stay in the address bar
    window.history.replaceState(null, "", window.location.pathname)
    stop(answer.message, "cj-info")
  })
}

// another link pasted in the same tab
window.addEventListener("hashchange", () => window.location.reload())

start().catch(() => stop(root.dataset.failed))
