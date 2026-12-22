// The requester's side of a requested secret (ADR-104). `SecretRequest` asks and shows the paste link once, so
// the server never keeps it in the screen. `SecretReveal` shows a pasted secret once: the text comes in the
// answer to the click, goes to the page and nowhere else.
export const SecretRequest = {
  mounted() {
    const find = selector => this.el.querySelector(selector)
    const button = find("#request-create")
    const error = find("[data-role=error]")
    const result = find("[data-role=result]")
    const link = find("#request-link")
    const copy = find("[data-action=copy]")
    const copyLabel = copy.textContent

    const fail = message => {
      error.textContent = message
      error.hidden = !message
    }

    button.disabled = false

    button.addEventListener("click", async () => {
      const subject = find("#request-subject")
      const email = find("#request-email")
      if (!subject.value.trim()) return fail(this.el.dataset.empty)

      fail("")
      button.disabled = true

      let reply
      try {
        reply = await this.pushEvent("request", {
          subject: subject.value,
          ttl: find("#request-ttl").value,
          email: email.value
        })
      } catch (_error) {
        reply = null
      }

      button.disabled = false
      if (!reply || !reply.ok) return fail((reply && reply.message) || this.el.dataset.failed)

      link.textContent = reply.link
      copy.textContent = copyLabel
      result.hidden = false
      subject.value = ""
      email.value = ""
    })

    copy.addEventListener("click", () => {
      if (!navigator.clipboard) return
      navigator.clipboard.writeText(link.textContent).then(() => {
        copy.textContent = this.el.dataset.copied
      })
    })
  }
}

export const SecretReveal = {
  mounted() {
    const root = this.el
    const find = selector => root.querySelector(selector)
    const box = find("[data-role=revealed]")
    const error = find("[data-role=error]")
    const title = find("[data-role=title]")
    const content = find("#requested-content")
    const copy = find("[data-action=copy]")
    const copyLabel = copy.textContent
    let secret = ""

    // the rows are re-rendered by the server: one listener on what stays
    document.addEventListener("click", (this.onClick = async event => {
      const button = event.target.closest && event.target.closest("[data-reveal]")
      if (!button || button.disabled) return
      if (!window.confirm(root.dataset.confirm)) return

      button.disabled = true
      let reply
      try {
        reply = await this.pushEvent("reveal", {id: button.dataset.reveal})
      } catch (_error) {
        reply = null
      }

      if (!reply || !reply.ok) {
        button.disabled = false
        error.textContent = (reply && reply.message) || root.dataset.failed
        error.hidden = false
        return
      }

      secret = reply.content
      error.hidden = true
      // as text, never as markup; which request it is and its text change together
      title.textContent = reply.title
      content.textContent = secret
      copy.textContent = copyLabel
      box.hidden = false
    }))

    copy.addEventListener("click", () => {
      if (!navigator.clipboard) return
      navigator.clipboard.writeText(secret).then(() => {
        copy.textContent = root.dataset.copied
      })
    })
  },

  destroyed() {
    document.removeEventListener("click", this.onClick)
  }
}
