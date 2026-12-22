defmodule TejenteWeb.SecretsJsTest do
  # OS13, OS15: what the two scripts of one-time secrets do when things fail, run under node on a small fake
  # of the page (only what they touch).
  use ExUnit.Case, async: true

  @assets Path.expand("../../assets/js", __DIR__)
  @node System.find_executable("node")
  if is_nil(@node), do: @moduletag(skip: "node is not installed")

  @fake """
  export const element = (fields = {}) => ({
    value: "", textContent: "", hidden: false, disabled: false, dataset: {}, listeners: {},
    addEventListener(name, fun) { this.listeners[name] = fun },
    click() { return this.listeners.click() },
    remove() {}, closest() { return this }, getAttribute() { return "csrf" },
    ...fields
  })
  export const define = (name, value) =>
    Object.defineProperty(globalThis, name, {value, configurable: true, writable: true})
  """

  @send """
  import {element, define} from "./fake.js"
  import {SecretSend} from "./secret_send.js"

  const parts = {
    "#secret-text": element({value: "the typed secret"}),
    "#secret-subject": element({value: "subject"}),
    "#secret-ttl": element({value: "3600"}),
    "#secret-email": element(),
    "#secret-create": element({disabled: true}),
    "[data-role=error]": element({hidden: true}),
    "[data-role=result]": element({hidden: true}),
    "#secret-link": element(),
    "[data-action=copy]": element({textContent: "Copy the link"})
  }
  const real = globalThis.crypto
  define("window", {crypto: real, location: {origin: "https://host"}})
  define("navigator", {clipboard: {writeText: async () => {}}})

  let answer
  const hook = {
    ...SecretSend,
    el: {dataset: {network: "estudio", failed: "FAILED", copied: "Copied"}, querySelector: s => parts[s]},
    pushEvent: () => answer()
  }
  hook.mounted()

  const button = parts["#secret-create"]
  const copy = parts["[data-action=copy]"]
  const error = parts["[data-role=error]"]
  const state = () => ({
    disabled: button.disabled, text: parts["#secret-text"].value,
    error: error.hidden ? "" : error.textContent
  })
  const settle = () => new Promise(resolve => setTimeout(resolve, 20))
  const press = async () => { await button.click().catch?.(() => {}); await settle() }
  const out = {}

  // no answer: the push is rejected (disconnected, or it timed out)
  answer = () => Promise.reject(new Error("push timeout"))
  await press()
  out.rejected = state()

  // an answer with nothing in it
  answer = () => Promise.resolve(null)
  await press()
  out.empty = state()

  // encrypting throws
  define("crypto", {getRandomValues: () => { throw new Error("no entropy") }, subtle: real.subtle})
  await press()
  out.encrypt = state()
  define("crypto", real)

  answer = () => Promise.resolve({ok: true, token: "t".repeat(43)})
  await press()
  out.first = {...state(), copy: copy.textContent}
  copy.click()
  await settle()
  out.copied = copy.textContent

  parts["#secret-text"].value = "another"
  parts["#secret-subject"].value = "again"
  await press()
  out.second = copy.textContent
  console.log(JSON.stringify(out))
  """

  @pickup """
  import {element, define} from "./fake.js"

  const [where] = process.argv.slice(2)
  const root = element({
    dataset: {stale: "STALE", failed: "FAILED"},
    innerHTML: "",
    shown: "",
    replaceChildren(child) { this.shown = child.textContent }
  })
  const parts = {
    "[data-role=message]": element({hidden: true}),
    "[data-action=send-pin]": element(),
    "[data-action=reveal]": element(),
    "#secret-pin": element({value: "123456"})
  }
  root.querySelector = selector => parts[selector]

  define("document", {
    getElementById: () => root,
    querySelector: () => element(),
    createElement: () => element({setAttribute() {}})
  })
  define("window", {
    crypto: globalThis.crypto,
    location: {hash: `#estudio.${"t".repeat(43)}.${"k".repeat(43)}`, pathname: "/s"},
    history: {replaceState() {}},
    addEventListener() {}
  })

  // what Plug answers to a stale CSRF token: a 403 that is not ours
  const stale = () => ({ok: false, status: 403, json: async () => { throw new Error("not json") }})
  const refusedPin = () => ({
    ok: false, status: 403, json: async () => ({error: "invalid_pin", message: "BAD PIN"})
  })
  define("fetch", async path => {
    if (where === "open") return stale()
    if (path === "/s/open") return {ok: true, status: 200, text: async () => "<div></div>"}
    return where === "badPin" ? refusedPin() : stale()
  })

  const settle = () => new Promise(resolve => setTimeout(resolve, 20))
  await import("./pickup.js")
  await settle()
  if (where === "pin") await parts["[data-action=send-pin]"].click()
  if (where === "reveal" || where === "badPin") await parts["[data-action=reveal]"].click()
  await settle()
  console.log(JSON.stringify({page: root.shown, message: parts["[data-role=message]"].textContent}))
  """

  defp run(dir, script, args \\ []) do
    for name <- ~w(secret_crypto.js secret_send.js pickup.js),
        do: File.cp!(Path.join(@assets, name), Path.join(dir, name))

    File.write!(Path.join(dir, "package.json"), ~s({"type": "module"}))
    File.write!(Path.join(dir, "fake.js"), @fake)
    File.write!(Path.join(dir, "check.js"), script)
    {output, 0} = System.cmd(@node, ["check.js" | args], cd: dir)
    Jason.decode!(output)
  end

  @tag :tmp_dir
  test "OS13 a failed creation keeps the typed secret and gives the button back", %{tmp_dir: dir} do
    out = run(dir, @send)

    for failure <- ~w(rejected empty encrypt) do
      assert out[failure] == %{
               "disabled" => false,
               "text" => "the typed secret",
               "error" => "FAILED"
             },
             failure
    end

    assert %{"disabled" => false, "text" => "", "error" => "", "copy" => "Copy the link"} =
             out["first"]

    assert out["copied"] == "Copied"
    # a new link is shown: the clipboard may still hold the previous one
    assert out["second"] == "Copy the link"
  end

  @tag :tmp_dir
  test "OS15 a page left open too long asks to be reloaded, whatever the link's state", %{
    tmp_dir: dir
  } do
    assert run(dir, @pickup, ["open"])["page"] == "STALE"
    assert run(dir, @pickup, ["pin"])["message"] == "STALE"
    assert run(dir, @pickup, ["reveal"])["message"] == "STALE"
    # our own 403 is still told as it is
    assert run(dir, @pickup, ["badPin"])["message"] == "BAD PIN"
  end
end
