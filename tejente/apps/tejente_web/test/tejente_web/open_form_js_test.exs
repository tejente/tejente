defmodule TejenteWeb.OpenFormJsTest do
  # FM63, FM68 (SPRINT-168): what the script of the public page of a form does with each answer, run under
  # node on a small fake of the page: what was written stays unless the server received it.
  use ExUnit.Case, async: true

  @assets Path.expand("../../assets/js", __DIR__)
  @node System.find_executable("node")
  if is_nil(@node), do: @moduletag(skip: "node is not installed")

  @script """
  const element = (fields = {}) => ({
    value: "", textContent: "", hidden: false, disabled: false, dataset: {}, listeners: {},
    focused: 0, removed: false,
    addEventListener(name, fun) { this.listeners[name] = fun },
    focus() { this.focused += 1 },
    remove() { this.removed = true },
    getAttribute() { return "csrf" },
    ...fields
  })
  const define = (name, value) =>
    Object.defineProperty(globalThis, name, {value, configurable: true, writable: true})

  const [mode, hash] = process.argv.slice(2)
  const loading = element()
  const button = element()
  const form = element({querySelector: () => button})
  const replaced = []
  let drawn = ""
  const root = element({
    dataset: {incomplete: "INCOMPLETE", failed: "FAILED", stale: "STALE"},
    replaceChildren() { replaced.push(true) },
    querySelector: s => (s === "form" && drawn.includes("FORM") ? form : s === "[data-loading]" ? loading : null)
  })
  Object.defineProperty(root, "innerHTML", {set: v => { drawn = v }, get: () => drawn})
  const message = element({hidden: true})
  const focusable = element()

  define("document", {
    getElementById: id => (id === "open-form" ? root : id === "open-form-message" ? message : focusable),
    querySelector: () => element()
  })
  define("window", {
    location: {hash: hash || `#estudio.${"t".repeat(43)}`, reload() {}},
    addEventListener() {}
  })
  define("FormData", class {
    *[Symbol.iterator]() {
      yield ["request", "r1"]
      yield ["version", "1"]
      yield ["form_data[name]", "the typed name"]
    }
  })

  const sent = []
  let answer
  const reply = (status, body) => () => ({ok: status < 300, status, json: async () => body})
  define("fetch", async (path, options) => {
    sent.push({path, body: JSON.parse(options.body)})
    if (path === "/f/open") {
      if (mode === "dead") return reply(404, {error: "gone", message: "GONE"})()
      return {ok: true, status: 200, text: async () => "FORM v1"}
    }
    return answer()
  })

  const settle = () => new Promise(resolve => setTimeout(resolve, 20))
  await import("./open_form.js")
  await settle()

  const press = async () => { await form.listeners.submit({preventDefault() {}}); await settle() }
  const state = () => ({
    page: drawn, message: message.textContent, disabled: button.disabled, replaced: replaced.length
  })
  const out = {requests: sent.length, open: state(), loading: loading.removed}

  if (mode === "send") {
    answer = reply(404, {error: "gone", message: "GONE"})
    await press()
    out.gone = state()
    answer = () => { throw new Error("offline") }
    await press()
    out.offline = state()
    answer = reply(429, {error: "daily_limit_reached", message: "FULL"})
    await press()
    out.full = state()
    answer = reply(409, {error: "form_changed", message: "CHANGED", html: "FORM v2", focus: null})
    await press()
    out.changed = state()
    const before = {field: focusable.focused, message: message.focused}
    answer = reply(422, {error: "invalid", message: "CHECK", html: "FORM v3", focus: "field-name"})
    await press()
    out.wrong = {
      ...state(), field: focusable.focused - before.field, taken: message.focused - before.message
    }
    answer = reply(200, {html: "RECEIVED"})
    await press()
    out.received = state()
    out.body = sent[1].body
    out.paths = [...new Set(sent.map(s => s.path))]
  }
  console.log(JSON.stringify(out))
  """

  defp run(args) do
    dir = Path.join(System.tmp_dir!(), "open-form-js-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)
    File.write!(Path.join(dir, "package.json"), ~s({"type": "module"}))

    for file <- ~w(open_form.js secret_page.js secret_crypto.js),
        do: File.cp!(Path.join(@assets, file), Path.join(dir, file))

    File.write!(Path.join(dir, "run.js"), @script)
    {out, 0} = System.cmd(@node, ["run.js" | args], cd: dir, stderr_to_stdout: true)
    Jason.decode!(out)
  end

  test "FM63 FM68 what was written stays on the page unless the server received it" do
    out = run(["send"])

    assert out["open"]["page"] == "FORM v1"

    for {step, message} <- [{"gone", "GONE"}, {"offline", "FAILED"}, {"full", "FULL"}] do
      assert %{"page" => "FORM v1", "message" => ^message, "disabled" => false, "replaced" => 0} =
               out[step]
    end

    assert %{"page" => "FORM v2", "message" => "CHANGED"} = out["changed"]
    # the first wrong field keeps the focus, and the message is said without taking it
    assert %{"page" => "FORM v3", "message" => "CHECK", "field" => 1, "taken" => 0} = out["wrong"]
    assert %{"page" => "RECEIVED", "message" => ""} = out["received"]

    assert out["body"] == %{
             "network" => "estudio",
             "token" => String.duplicate("t", 43),
             "request" => "r1",
             "version" => "1",
             "form_data" => %{"name" => "the typed name"}
           }

    assert out["paths"] == ["/f/open", "/f/send"]
  end

  test "FM63 a link that does not work, or an incomplete address, says so" do
    assert %{"open" => %{"message" => "GONE"}, "loading" => true} = run(["dead"])

    assert %{"requests" => 0, "open" => %{"message" => "INCOMPLETE"}} =
             run(["send-none", "#estudio.short"])
  end
end
