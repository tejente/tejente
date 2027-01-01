defmodule TejenteWeb.NetworkImportJsTest do
  # NI16 (SPRINT-182): how the page of an import sends a large file, run under node on a fake file and server:
  # by parts, never whole, and going on where it was after the connection dropped.
  use ExUnit.Case, async: true

  @assets Path.expand("../../assets/js", __DIR__)
  @node System.find_executable("node")
  if is_nil(@node), do: @moduletag(skip: "node is not installed")

  @script """
  import {sendPackage} from "./network_import.js"

  const log = []
  const file = {
    size: 25, name: "p.zip", lastModified: 1,
    slice: (a, b) => ({from: a, to: Math.min(b, 25)}),
    arrayBuffer: () => { throw new Error("the whole file was read") }
  }

  const reply = (status, body) => ({status, ok: status < 300, json: async () => body})
  const html = (status, redirected = false) => ({
    status, redirected, ok: status < 300,
    json: async () => { throw new SyntaxError("<!DOCTYPE") }
  })

  const server = options => {
    const kept = new Set(options.kept || [])
    let drops = options.drops || 0
    let state = options.state || "uploading"
    return async (url, request = {}) => {
      const method = request.method || "GET"
      log.push(method + " " + url.replace("/admin/networks/imports", ""))
      if (options.every) return options.every
      if (method === "POST" && url === "/admin/networks/imports") {
        const asked = JSON.parse(request.body)
        if (options.mail) log.push("asked " + asked.email + " " + request.headers.accept)
        if (options.refuse) return reply(422, {error: "too large", field: "file"})
        if (options.over && asked.request_id === "first")
          return reply(200, {id: "old", state: options.over, part_size: 10, parts: 3, received: []})
        return reply(200, {id: "imp", state, part_size: 10, parts: 3, received: [...kept]})
      }
      if (method === "PUT") {
        if (options.part) return options.part
        const number = Number(url.split("/").pop())
        if (number === 2 && drops > 0) { drops--; throw new TypeError("offline") }
        log.push("slice " + request.body.from + "-" + request.body.to)
        kept.add(number)
        return reply(204, {})
      }
      if (url.endsWith("/submit")) {
        const sent = JSON.parse(request.body)
        log.push("submit " + sent.email + " " + sent.network_id)
        return options.submit || reply(200, {state: "queued"})
      }
      return reply(200, {id: "imp", state, part_size: 10, parts: 3, received: [...kept]})
    }
  }

  const run = async (name, options) => {
    log.length = 0
    const ids = ["first", "second"]
    const progress = []
    const stalls = []
    const result = await sendPackage({
      file, email: "a@b.es", networkId: "", csrf: "t",
      requestId: () => ids.shift(),
      fetch: server(options),
      sleep: async ms => { stalls.push(ms) },
      onProgress: (sent, total) => progress.push(sent + "/" + total),
      onStall: () => progress.push("stalled"),
      stopped: () => false
    })
    console.log(name + " " + JSON.stringify({result, log, progress, stalls}))
  }

  await run("whole", {})
  await run("resumed", {kept: [1]})
  await run("dropped", {drops: 2})
  await run("refused", {refuse: true})
  await run("failed_before", {over: "failed"})
  await run("already_sent", {over: "queued"})
  await run("bad_email", {submit: reply(422, {error: "not valid", field: "email"})})
  await run("asks_email", {mail: true})
  await run("forbidden_page", {every: html(403)})
  await run("too_large_page", {every: html(413)})
  await run("log_in_page", {every: html(200)})
  await run("redirected", {every: html(200, true)})
  await run("empty_json", {every: reply(200, {})})
  await run("signed_out", {every: reply(401, {error: "Your session has ended."})})
  await run("storage_down", {part: reply(503, {error: "The server cannot keep the file now."})})
  """

  setup_all do
    dir = Path.join(System.tmp_dir!(), "import-js-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)
    File.write!(Path.join(dir, "package.json"), ~s({"type": "module"}))
    File.cp!(Path.join(@assets, "network_import.js"), Path.join(dir, "network_import.js"))
    File.write!(Path.join(dir, "run.js"), @script)
    {output, 0} = System.cmd(@node, ["run.js"], cd: dir, stderr_to_stdout: true)

    results =
      for line <- String.split(output, "\n", trim: true), into: %{} do
        [name, json] = String.split(line, " ", parts: 2)
        {name, JSON.decode!(json)}
      end

    %{results: results}
  end

  test "NI16 the file goes by parts, each a slice of it, and then it is handed over", %{
    results: %{"whole" => run}
  } do
    assert run["log"] == [
             "POST ",
             "PUT /imp/parts/1",
             "slice 0-10",
             "PUT /imp/parts/2",
             "slice 10-20",
             "PUT /imp/parts/3",
             "slice 20-25",
             "POST /imp/submit",
             "submit a@b.es "
           ]

    assert run["progress"] == ["0/3", "1/3", "2/3", "3/3"]
    assert run["result"] == %{"ok" => true, "id" => "imp"}
  end

  test "NI16 parts already received are not sent again", %{results: %{"resumed" => run}} do
    refute "PUT /imp/parts/1" in run["log"]
    assert "PUT /imp/parts/2" in run["log"]
    assert run["result"] == %{"ok" => true, "id" => "imp"}
  end

  test "NI16 a dropped connection is waited for and the upload goes on", %{
    results: %{"dropped" => run}
  } do
    assert "stalled" in run["progress"]
    assert run["stalls"] == [1000, 2000]
    # it asks what arrived before sending again
    assert "GET /imp" in run["log"]
    assert Enum.count(run["log"], &(&1 == "slice 0-10")) == 1
    assert run["result"] == %{"ok" => true, "id" => "imp"}
  end

  test "NI16 a refusal stops it with what the server says", %{results: results} do
    assert results["refused"]["result"] == %{"error" => "too large", "field" => "file"}
    assert results["bad_email"]["result"] == %{"error" => "not valid", "field" => "email"}
  end

  test "NI16 after one that failed the same file is a new import", %{
    results: %{"failed_before" => run}
  } do
    assert Enum.count(run["log"], &(&1 == "POST ")) == 2
    assert "PUT /imp/parts/1" in run["log"]
  end

  test "NI16 one already handed over is not sent again", %{results: %{"already_sent" => run}} do
    assert run["log"] == ["POST "]
    assert run["result"] == %{"already" => true, "id" => "old"}
  end

  test "NI16 the e-mail goes with the asking, as JSON is accepted", %{
    results: %{"asks_email" => run}
  } do
    assert "asked a@b.es application/json" in run["log"]
  end

  test "NI16 an answer that is not the server's word is a failure, never a file that arrived", %{
    results: results
  } do
    for name <- ~w(forbidden_page log_in_page redirected signed_out) do
      assert {name, results[name]["result"]} == {name, %{"expired" => true}}
    end

    for name <- ~w(too_large_page empty_json) do
      assert {name, results[name]["result"]} == {name, %{"error" => nil}}
    end
  end

  test "NI16 a server that cannot keep the parts is not asked for ever, and what it says is shown",
       %{results: %{"storage_down" => run}} do
    assert run["result"] == %{"error" => "The server cannot keep the file now."}
    assert length(run["stalls"]) == 5
  end
end
