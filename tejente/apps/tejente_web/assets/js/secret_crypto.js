// One-time secrets (ADR-103): the encryption the browser does, with WebCrypto and nothing else.
// AES-256-GCM, a fresh random key and IV per secret, and the version and the network as additional data.
// The key stays in the browser: it only ever travels in the fragment of the link.

export const MAX_BYTES = 10240

const encoder = new TextEncoder()

export function toBase64Url(bytes) {
  let binary = ""
  for (const byte of bytes) binary += String.fromCharCode(byte)
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "")
}

export function fromBase64Url(text) {
  const binary = atob(text.replace(/-/g, "+").replace(/_/g, "/"))
  return Uint8Array.from(binary, char => char.charCodeAt(0))
}

export const byteLength = text => encoder.encode(text).length

const additionalData = network => encoder.encode(`tejente-secret|v1|${network}`)

const algorithm = (iv, network) => ({
  name: "AES-GCM",
  iv,
  additionalData: additionalData(network),
  tagLength: 128
})

export async function encryptSecret(text, network) {
  const {subtle} = globalThis.crypto
  const key = globalThis.crypto.getRandomValues(new Uint8Array(32))
  const iv = globalThis.crypto.getRandomValues(new Uint8Array(12))
  const imported = await subtle.importKey("raw", key, "AES-GCM", false, ["encrypt"])
  const sealed = await subtle.encrypt(algorithm(iv, network), imported, encoder.encode(text))

  return {
    ciphertext: toBase64Url(new Uint8Array(sealed)),
    iv: toBase64Url(iv),
    key: toBase64Url(key)
  }
}

// Throws when the key is not the one, or anything was altered.
export async function decryptSecret({ciphertext, iv, key, network}) {
  const {subtle} = globalThis.crypto
  const imported = await subtle.importKey("raw", fromBase64Url(key), "AES-GCM", false, ["decrypt"])
  const opened = await subtle.decrypt(
    algorithm(fromBase64Url(iv), network),
    imported,
    fromBase64Url(ciphertext)
  )

  return new TextDecoder("utf-8", {fatal: true}).decode(opened)
}

export const buildLink = (origin, network, token, key) => `${origin}/s#${network}.${token}.${key}`

// `#<network>.<token>.<key>`; anything else is not a link.
export function parseFragment(hash) {
  const match = /^#?([a-z0-9][a-z0-9-]{0,62})\.([A-Za-z0-9_-]{43})\.([A-Za-z0-9_-]{43})$/.exec(hash)
  return match && {network: match[1], token: match[2], key: match[3]}
}
