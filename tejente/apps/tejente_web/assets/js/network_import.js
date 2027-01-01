// The upload of the package of a network (NI16). It goes by the parts the server asks for, each one a slice of
// the file, so that it is never whole in memory. A dropped connection is waited for and the upload goes on with
// what did not arrive, while the page is open. The server says what to show, already in the reader's language.

const base = "/admin/networks/imports"
const ended = ["failed", "cancelled"]
const longest = 15000
// how many times a server that answers it cannot is asked; a lost connection is waited for without end
const patience = 5

class Refused extends Error {
  constructor(body) {
    super("refused")
    this.body = body
  }
}

class Busy extends Refused {}
class Expired extends Error {}
class NoPassword extends Error {}
class Stopped extends Error {}

// an unlock whose answer did not come: it may have spent a try, so only the person sends it again
class Unanswered extends Error {
  constructor(message) {
    super("unanswered")
    this.message = message
  }
}

// what a file with a password starts with (NI24)
const magic = "TJNP"

export const isProtected = async file => {
  const bytes = new Uint8Array(await file.slice(0, magic.length).arrayBuffer())
  return String.fromCharCode(...bytes) === magic
}

export async function sendPackage(options) {
  const {file, email, networkId, csrf, requestId, sleep, onProgress, onStall, stopped} = options
  const password = options.password || ""
  const ask = options.fetch
  let wait = 1000

  const answer = async (method, url, body, json = true) => {
    const headers = {"x-csrf-token": csrf, accept: "application/json"}
    if (json && body !== undefined) headers["content-type"] = "application/json"
    if (!json) headers["content-type"] = "application/octet-stream"
    const response = await ask(url, {
      method, headers, body: json && body !== undefined ? JSON.stringify(body) : body
    })
    // sent somewhere else, such as to the log-in: nothing of it is the server's answer to this
    if (response.redirected || response.status === 401) throw new Expired()
    const answered = response.status === 204 ? {} : await response.json().catch(() => null)
    if (response.status >= 500 || response.status === 408 || response.status === 429) {
      throw new Busy(answered || {})
    }
    if (!response.ok) {
      // the page of a token the server no longer takes
      if (response.status === 403 && !answered?.error) throw new Expired()
      throw new Refused(answered || {})
    }
    // a page where data was expected
    if (answered === null) throw new Expired()
    return answered
  }

  // an import as the server tells it; anything else is not taken as its answer
  const job = answered => {
    if (!answered.id || !answered.state) throw new Refused({})
    return answered
  }

  // what the network or a busy server does is tried again; what the server refuses is not
  const through = async work => {
    let busy = 0
    for (;;) {
      if (stopped()) throw new Stopped()
      try {
        const result = await work()
        wait = 1000
        return result
      } catch (error) {
        if (error instanceof Busy) {
          if (++busy > patience) throw error
        } else if (error instanceof Refused || error instanceof Expired || error instanceof Stopped
            || error instanceof NoPassword) {
          throw error
        }
        onStall()
        await sleep(wait)
        wait = Math.min(wait * 2, longest)
      }
    }
  }

  const protectedFile = await isProtected(file)
  // asked at once, before anything is sent
  if (protectedFile && !password) return {needPassword: true}

  const begin = () =>
    through(async () =>
      job(await answer("POST", base, {request_id: requestId(), size: file.size, email})))

  try {
    let current = await begin()
    // the one this file had before ended: the same file is a new import
    if (ended.includes(current.state)) current = await begin()
    const id = current.id
    if (current.state !== "uploading") return {already: true, id}

    const kept = new Set(current.received)
    let stale = false
    // a file with a password is opened as soon as its first part is there, before the rest is sent
    let locked = !!current.locked
    let opened = false
    const open = async () => {
      if (opened || !(locked || (protectedFile && kept.has(1)))) return
      if (!password) throw new NoPassword()
      if (stopped()) throw new Stopped()
      try {
        await answer("POST", `${base}/${id}/unlock`, {password})
      } catch (error) {
        if (error instanceof Busy) throw new Unanswered(error.body.error || "")
        if (error instanceof Refused || error instanceof Expired) throw error
        throw new Unanswered("")
      }
      opened = true
    }
    onProgress(kept.size, current.parts)
    await open()

    for (let number = 1; number <= current.parts; number++) {
      if (kept.has(number)) continue
      const from = (number - 1) * current.part_size
      await through(async () => {
        // after a failure, ask what arrived before sending again
        if (stale) {
          const now = await answer("GET", `${base}/${id}`)
          stale = false
          now.received.forEach(part => kept.add(part))
          locked = locked || !!now.locked
          if (kept.has(number)) return
        }
        try {
          const answered = await answer("PUT", `${base}/${id}/parts/${number}`,
            file.slice(from, from + current.part_size), false)
          locked = locked || !!answered.locked
        } catch (error) {
          stale = true
          throw error
        }
        kept.add(number)
      })
      onProgress(kept.size, current.parts)
      await open()
    }

    let unsure = false
    await through(async () => {
      if (unsure) {
        const now = await answer("GET", `${base}/${id}`)
        if (now.state !== "uploading") return
      }
      unsure = true
      const handed = await answer("POST", `${base}/${id}/submit`, {email, network_id: networkId})
      if (!handed.state) throw new Refused({})
    })
    return {ok: true, id}
  } catch (error) {
    if (error instanceof Refused) return {error: error.body.error || null, field: error.body.field}
    if (error instanceof Expired) return {expired: true}
    if (error instanceof NoPassword) return {needPassword: true}
    if (error instanceof Unanswered) return {error: error.message || null, field: "password"}
    if (error instanceof Stopped) return {stopped: true}
    throw error
  }
}

// the id by which a file is asked for again without making a second import
const newId = () =>
  Array.from(crypto.getRandomValues(new Uint8Array(16)), byte => byte.toString(16).padStart(2, "0")).join("")

// The form of the page: a hook on an element the server does not redraw, so that the file chosen stays. Its
// texts and whether another address is asked for come in `data-*`.
export const NetworkImport = {
  mounted() {
    this.ids = new Map()
    this.running = false
    this.halted = false
    this.sentId = null
    this.leaving = event => { event.preventDefault() }
    const part = role => this.el.querySelector(`[data-role=${role}]`)
    this.parts = {
      file: part("file"), email: part("email"), password: part("password"),
      passwordRow: part("password-row"), address: part("address"), addressRow: part("address-row"),
      send: part("send"), stop: part("stop"), bar: part("bar"), progress: part("progress"),
      text: part("text")
    }
    this.el.addEventListener("submit", event => {
      event.preventDefault()
      this.send()
    })
    this.parts.stop.addEventListener("click", () => { this.halted = true })
    this.parts.file.addEventListener("change", () => this.chosen())
    this.locked = false
    this.show()
  },

  // NI24: a file with a password asks for it as soon as it is chosen
  async chosen() {
    const file = this.parts.file.files[0]
    this.parts.password.value = ""
    this.wrong(null, "")
    const locked = !!file && await isProtected(file)
    // another one was chosen meanwhile
    if (file !== this.parts.file.files[0]) return
    this.locked = locked
    this.show()
    this.say(locked ? this.el.dataset.protected : "")
    if (locked) this.parts.password.focus()
  },

  updated() {
    this.show()
    // what was said of a file whose import is over no longer holds
    if (this.sentId && this.el.dataset.ended.split(" ").includes(this.sentId)) {
      this.sentId = null
      this.say("")
    }
  },

  destroyed() {
    this.halted = true
    window.removeEventListener("beforeunload", this.leaving)
  },

  // another address is asked for only when the one of the package is taken
  show() {
    this.parts.passwordRow.hidden = !this.locked
    this.parts.addressRow.hidden = this.el.dataset.taken !== "true" && !this.parts.address.value
  },

  say(text) {
    if (this.parts.text.textContent !== text) this.parts.text.textContent = text
  },

  wrong(field, message) {
    for (const name of ["file", "email", "password", "address"]) {
      const input = this.parts[name]
      const error = this.el.querySelector(`#${input.id}-error`)
      const mine = (field === "network_id" ? "address" : field) === name
      error.hidden = !mine
      error.textContent = mine ? "! " + message : ""
      if (mine) {
        input.setAttribute("aria-invalid", "true")
        input.setAttribute("aria-describedby", error.id)
        if (name === "address") this.parts.addressRow.hidden = false
        input.focus()
      } else {
        input.removeAttribute("aria-invalid")
        input.removeAttribute("aria-describedby")
      }
    }
  },

  busy(running) {
    this.running = running
    this.parts.send.disabled = running
    this.parts.stop.hidden = !running
    this.parts.progress.hidden = !running
    if (running) window.addEventListener("beforeunload", this.leaving)
    else window.removeEventListener("beforeunload", this.leaving)
  },

  async send() {
    if (this.running) return
    const texts = this.el.dataset
    const file = this.parts.file.files[0]
    this.wrong(null, "")
    if (!file) return this.wrong("file", texts.choose)
    if (file.size > Number(texts.max)) return this.wrong("file", texts.tooLarge)

    const key = `${file.name}|${file.size}|${file.lastModified}`
    let fresh = false
    this.halted = false
    this.sentId = null
    this.say("")
    this.busy(true)
    let reported = -1

    try {
      const result = await sendPackage({
        file,
        email: this.parts.email.value,
        password: this.locked ? this.parts.password.value : "",
        networkId: this.parts.addressRow.hidden ? "" : this.parts.address.value,
        csrf: document.querySelector("meta[name='csrf-token']").getAttribute("content"),
        // asked twice only when what the file had before ended
        requestId: () => {
          if (fresh || !this.ids.has(key)) this.ids.set(key, newId())
          fresh = true
          return this.ids.get(key)
        },
        fetch: (url, request) => window.fetch(url, request),
        sleep: ms => new Promise(resolve => setTimeout(resolve, ms)),
        stopped: () => this.halted,
        onStall: () => this.say(texts.waiting),
        onProgress: (sent, total) => {
          this.parts.bar.max = total
          this.parts.bar.value = sent
          // said every tenth, so that a screen reader is not told of each part
          const tenth = Math.floor(sent * 10 / total)
          if (tenth !== reported || this.parts.text.textContent === texts.waiting) {
            reported = tenth
            this.say(texts.sending.replace("{percent}", Math.floor(sent * 100 / total)))
          }
        }
      })

      if (result.needPassword) {
        this.locked = true
        this.show()
        this.say("")
        this.wrong("password", texts.needPassword)
      } else if (result.ok || result.already) {
        // not kept on the page once the server has what it needs
        this.parts.password.value = ""
        this.say(result.already ? texts.already : texts.sent)
        this.sentId = result.id
        this.pushEvent("sent", {})
      } else if (result.stopped) {
        this.say(texts.stopped)
      } else if (result.expired) {
        this.say("")
        this.wrong("file", texts.expired)
      } else {
        this.say("")
        this.wrong(result.field || "file", result.error || texts.failed)
      }
    } catch (_error) {
      this.say(texts.failed)
    } finally {
      this.busy(false)
    }
  }
}
