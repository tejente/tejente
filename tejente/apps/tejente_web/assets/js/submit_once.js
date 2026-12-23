// A plain form marked `data-submit-once` is sent once: a second click would post it again, and the answer
// shown would be the one of the second request. Coming back to the page (the back/forward cache) frees it.
export function submitOnce(document, window, later = fun => setTimeout(fun, 0)) {
  const buttons = form => form.querySelectorAll("button[type=submit]")

  document.addEventListener("submit", event => {
    const form = event.target
    if (!form.matches("form[data-submit-once]")) return
    if (form.dataset.sent) return event.preventDefault()
    form.dataset.sent = "true"
    // after the browser has read the form
    later(() => buttons(form).forEach(button => { button.disabled = true }))
  })

  window.addEventListener("pageshow", () => {
    document.querySelectorAll("form[data-submit-once]").forEach(form => {
      delete form.dataset.sent
      buttons(form).forEach(button => { button.disabled = false })
    })
  })
}
