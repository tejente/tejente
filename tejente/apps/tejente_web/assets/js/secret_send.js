// The sender's side of a one-time secret (ADR-103): encrypts what was typed and pushes only the ciphertext.
// The fields have no name and sit outside any form, so nothing else can carry the text.
import {MAX_BYTES, byteLength, buildLink, encryptSecret} from "./secret_crypto.js"

export const SecretSend = {
  mounted() {
    const root = this.el
    const find = selector => root.querySelector(selector)
    const text = find("#secret-text")
    const button = find("#secret-create")
    const error = find("[data-role=error]")
    const result = find("[data-role=result]")
    const link = find("#secret-link")
    const copy = find("[data-action=copy]")

    const fail = message => {
      error.textContent = message
      error.hidden = !message
    }

    if (!window.crypto || !window.crypto.subtle) {
      fail(root.dataset.noCrypto)
      return
    }

    button.disabled = false

    button.addEventListener("click", async () => {
      const subject = find("#secret-subject").value
      const secret = text.value
      if (!secret || !subject.trim()) return fail(root.dataset.empty)
      if (byteLength(secret) > MAX_BYTES) return fail(root.dataset.tooBig)

      fail("")
      button.disabled = true
      const network = root.dataset.network
      const sealed = await encryptSecret(secret, network)
      const email = find("#secret-email")

      this.pushEvent(
        "create",
        {
          subject,
          ciphertext: sealed.ciphertext,
          iv: sealed.iv,
          ttl: find("#secret-ttl").value,
          email: email ? email.value : ""
        },
        reply => {
          button.disabled = false
          if (!reply.ok) return fail(reply.message)

          link.textContent = buildLink(window.location.origin, network, reply.token, sealed.key)
          result.hidden = false
          text.value = ""
          find("#secret-subject").value = ""
          if (email) email.value = ""
        }
      )
    })

    copy.addEventListener("click", () => {
      if (!navigator.clipboard) return
      navigator.clipboard.writeText(link.textContent).then(() => {
        copy.textContent = root.dataset.copied
      })
    })
  }
}
