defmodule TejenteWeb.OpenFormTest do
  # FM61-FM70 (SPRINT-168, ADR-153): the public page of an open link, over HTTP, with no session, in
  # networks this test creates.
  use TejenteWeb.Test.ConnCase, async: false

  import ExUnit.CaptureLog

  alias Tejente.Knowledge.Claims.Application.Decide

  alias Tejente.Knowledge.Forms.Application.{
    Create,
    LinkCreate,
    LinkRevoke,
    Pause,
    Publish,
    Submissions,
    Update
  }

  alias Tejente.Knowledge.Shared.Infrastructure.Repo
  alias Tejente.Knowledge.Test.QueryCount
  alias Tejente.Knowledge.Work.Application.Get, as: WorkGet
  alias Tejente.Knowledge.Workflows.Application.Propose
  alias Tejente.Networks.Networks.Application.{ResumeNetwork, SuspendNetwork}
  alias Tejente.Shared.Actor
  alias TejenteWeb.Test.{AuthHelpers, McpHelpers, WebHelpers}

  @network "openforms"
  @areas [
    %{
      "id" => "payroll",
      "owner" => "role:partner",
      "policy" => %{
        "level" => "open",
        "defaultVisibility" => "role:partner",
        "forbiddenData" => ["national_id"]
      }
    }
  ]

  @fields [
    %{key: "name", label: "Full name", type: :short_text, required: true},
    %{key: "why", label: "Why", type: :long_text},
    %{key: "days", label: "Days", type: :number},
    %{key: "kind", label: "Kind", type: :option, options: ["holidays", "leave"]}
  ]

  setup do
    McpHelpers.create_network(@network, @areas)
    marta = AuthHelpers.create_user()
    McpHelpers.add_member(@network, marta, "marta", ["role:partner"])
    Application.put_env(:tejente_web, :open_form_dead_floor_ms, 60)
    on_exit(fn -> Application.delete_env(:tejente_web, :open_form_dead_floor_ms) end)
    %{marta: marta}
  end

  # ── seeding, through the core ───────────────────────────────────────────────

  defp deps, do: WebHelpers.deps(@network)
  defp req, do: "r-#{System.unique_integer([:positive])}"

  defp form!(extra \\ %{}) do
    cmd =
      Map.merge(
        %{request_id: req(), area: "payroll", name: "Time off", fields: @fields},
        extra
      )

    {:ok, %{form_id: id}} = Create.run(deps(), "marta", cmd)
    {:ok, _} = Publish.run(deps(), "marta", %{request_id: req(), id: id})
    id
  end

  defp link!(form, extra \\ %{}) do
    cmd = Map.merge(%{request_id: req(), id: form, name: "Website"}, extra)
    {:ok, %{link_id: id, token: token}} = LinkCreate.run(deps(), "marta", cmd)
    {id, token.()}
  end

  defp revoke!(link),
    do: {:ok, _} = LinkRevoke.run(deps(), "marta", %{request_id: req(), id: link})

  defp bag(form) do
    {:ok, page} = Submissions.run(deps(), "marta", %{id: form})
    page.submissions
  end

  defp workflow! do
    {:ok, created} =
      Propose.run(deps(), "marta", %{
        request_id: req(),
        area: "payroll",
        name: "Time off requests",
        phases: [
          %{
            name: "Ask",
            responsible: %{person: "marta"},
            closes: "Asked",
            work_title: "Look at {case}"
          }
        ]
      })

    {:ok, %{results: [%{ok: true}]}} =
      Decide.run(deps(), "marta", %{
        request_id: req(),
        ids: [created.version_id],
        action: :approve
      })

    created.workflow_id
  end

  # ── the sender ──────────────────────────────────────────────────────────────

  # the language the test reads in, unless it says another
  defp post_to(path, body, headers \\ []) do
    headers = Enum.uniq_by(headers ++ [{"accept-language", "en"}], &elem(&1, 0))

    conn =
      Enum.reduce(headers, build_conn(), fn {k, v}, conn -> put_req_header(conn, k, v) end)

    conn
    |> put_req_header("content-type", "application/json")
    |> post("/f/" <> path, if(is_binary(body), do: body, else: Jason.encode!(body)))
  end

  defp open(token, headers \\ []),
    do: post_to("open", %{network: @network, token: token}, headers)

  defp nonce, do: 16 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)

  defp send_it(token, extra \\ %{}, headers \\ []) do
    body =
      Map.merge(
        %{
          network: @network,
          token: token,
          request: nonce(),
          version: 1,
          form_data: %{"name" => "Zyxanon"}
        },
        extra
      )

    post_to("send", body, headers)
  end

  defp reference(conn) do
    %{"html" => html} = json_response(conn, 200)

    html
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("#form-reference")
    |> LazyHTML.text()
    |> String.trim()
  end

  defp parsed(html), do: LazyHTML.from_fragment(html)
  defp found(html, selector), do: html |> parsed() |> LazyHTML.query(selector)
  defp text(html, selector), do: html |> found(selector) |> LazyHTML.text()

  defp value(html, selector),
    do: html |> found(selector) |> LazyHTML.attribute("value") |> List.first()

  test "FM61 FM71 somebody with no session sends a form and a case opens, with nobody as author" do
    workflow = workflow!()
    form = form!(%{destination: %{workflow_id: workflow}})
    {_, token} = link!(form, %{name: "Shop window"})

    assert html_response(get(build_conn(), "/f"), 200) =~ "id=\"open-form\""
    html = html_response(open(token), 200)
    assert text(html, "#open-form-network") =~ @network
    assert html =~ "Full name"

    reference = reference(send_it(token))

    assert [sent] = bag(form)
    assert sent.id == reference
    assert sent.origin == :link
    assert sent.origin_note == "Received by an open form, not identified: Shop window"
    refute Map.has_key?(sent, :submitted_by)
    assert sent.case_id

    c = deps().cases.get(deps().scope, sent.case_id)
    assert c.author == "system"
    work_id = hd(c.steps).work_id

    assert {:ok, %{author: "system", form: %{origin_note: note}}} =
             WorkGet.run(deps(), "marta", %{id: work_id})

    assert note =~ "not identified: Shop window"
  end

  test "FM64 no leak: the page and its answers hold the form of the link and nothing else" do
    form = form!(%{description: "Ask for days"})
    {link, token} = link!(form, %{name: "Internal label of the link"})
    reference(send_it(token, %{form_data: %{"name" => "Somebody Else"}}))

    opened = open(token)
    sent = send_it(token)
    reference = reference(sent)

    for body <- [response(opened, 200), response(sent, 200)],
        secret <- ["payroll", form, link, "Internal label", "Somebody Else", "marta", token] do
      refute body =~ secret
    end

    # the reference opens nothing: no address takes it without signing in
    for path <- ["/f?#{reference}", "/n/#{@network}/submissions/#{reference}"] do
      conn = get(build_conn(), path)
      refute conn.resp_body =~ "Zyxanon"
    end
  end

  test "FM79 a token that is nobody's costs one look at the links and nothing else" do
    form = form!()
    {_, token} = link!(form)
    unknown = String.duplicate("a", 43)

    for path <- ["open", "send"],
        {network, given} <- [{@network, unknown}, {@network, 7}, {"nowhere", token}] do
      {conn, statements} =
        QueryCount.count(fn -> post_to(path, %{network: network, token: given}) end)

      assert conn.status == 404
      assert [%{repo: :knowledge, sql: read}] = QueryCount.reads(statements)
      assert read =~ "knowledge.form_links"
      # the transaction of the look, its role and network and their reset
      assert Enum.all?(statements, &(&1.repo == :knowledge))
      assert length(statements) <= 5
    end

    {conn, statements} = QueryCount.count(fn -> open(token) end)
    assert conn.status == 200
    assert length(QueryCount.reads(statements)) > 1
  end

  test "FM63 every link that does not work answers the same bytes, headers included" do
    form = form!()
    {revoked, revoked_token} = link!(form)
    revoke!(revoked)
    {_, ended_token} = link!(form, %{ends_at: DateTime.add(DateTime.utc_now(), 1)})
    {_, token} = link!(form)
    assert open(token).status == 200
    Process.sleep(1100)

    unknown = String.duplicate("a", 43)

    bodies = [
      %{network: @network, token: revoked_token},
      %{network: @network, token: ended_token},
      %{network: @network, token: unknown},
      %{network: @network, token: "short"},
      %{network: @network, token: 7},
      %{network: @network},
      %{network: "nowhere", token: token},
      %{network: "no\u0000where", token: token},
      %{},
      "not json",
      ~s({"network":"#{@network}","token":"\xff\xfe"}),
      <<255, 254, 0>>,
      "[1]"
    ]

    shown = &{&1.status, Enum.sort(&1.resp_headers), &1.resp_body}

    for path <- ["open", "send"] do
      answers = Enum.map(bodies, &shown.(post_to(path, &1)))
      assert [{404, _, body}] = Enum.uniq(answers)
      assert body =~ "Nothing was sent."
    end

    reference = shown.(post_to("open", %{network: @network, token: unknown}))
    {:ok, _} = Pause.run(deps(), "marta", %{request_id: req(), id: form})
    assert shown.(open(token)) == reference
    assert shown.(send_it(token)) == reference
    {:ok, _} = Publish.run(deps(), "marta", %{request_id: req(), id: form})
    assert open(token).status == 200

    :ok = lifecycle(SuspendNetwork)
    assert shown.(open(token)) == reference
    assert shown.(send_it(token)) == reference
    :ok = lifecycle(ResumeNetwork)
    assert open(token).status == 200

    archive!(form)
    assert shown.(open(token)) == reference
    assert shown.(send_it(token)) == reference
  end

  defp lifecycle(use_case) do
    result = use_case.run(%{actor: Actor.system(), id: @network})
    TejenteWeb.Test.drain_all()
    if match?({:error, _}, result), do: result, else: :ok
  end

  defp archive!(form) do
    {:ok, _} =
      Tejente.Knowledge.Forms.Application.Archive.run(deps(), "marta", %{
        request_id: req(),
        id: form
      })
  end

  test "FM63 no dead answer comes sooner than the floor" do
    form = form!()
    {revoked, token} = link!(form)
    revoke!(revoked)

    for token <- [token, String.duplicate("a", 43), "x"] do
      {microseconds, conn} = :timer.tc(fn -> open(token) end)
      assert conn.status == 404
      assert microseconds >= 60_000
    end
  end

  test "FM70 the page and its answers are closed to caches, referrers, frames and forged posts" do
    form = form!()
    {_, token} = link!(form)
    page = get(build_conn(), "/f")

    for conn <- [page, open(token), send_it(token), open("x")] do
      assert get_resp_header(conn, "cache-control") == ["no-store"]
      assert get_resp_header(conn, "referrer-policy") == ["no-referrer"]
      assert get_resp_header(conn, "x-robots-tag") == ["noindex, nofollow"]
      assert get_resp_header(conn, "x-frame-options") == ["DENY"]
      assert [csp] = get_resp_header(conn, "content-security-policy")
      assert csp =~ "default-src 'none'"
      assert csp =~ "frame-ancestors 'none'"
      assert csp =~ "form-action 'none'"
      refute csp =~ "unsafe"
    end

    html = html_response(page, 200)
    assert html =~ "/assets/js/open_form.js"
    refute html =~ "app.js"
    refute html =~ "data-phx"
    refute html =~ ~r{(src|href)="(https?:)?//}

    assert_error_sent 403, fn ->
      build_conn()
      |> Plug.Test.init_test_session(%{})
      |> Map.update!(:private, &Map.delete(&1, :plug_skip_csrf_protection))
      |> put_req_header("content-type", "application/json")
      |> post("/f/send", Jason.encode!(%{network: @network, token: token}))
    end

    assert bag(form) |> length() == 1
  end

  test "FM70 a body over the limit is refused before any work, alive link or not" do
    form = form!()
    {_, token} = link!(form)
    big = %{form_data: %{"why" => String.duplicate("z", 160_000)}}

    for token <- [token, "x"] do
      conn = send_it(token, big)
      assert %{"error" => "too_large"} = json_response(conn, 413)
      assert get_resp_header(conn, "cache-control") == ["no-store"]
    end

    assert bag(form) == []

    # under it, the 64 KB of a submission are what is checked
    over = %{form_data: %{"name" => "a", "why" => String.duplicate("z", 70_000)}}
    assert json_response(send_it(token, over), 422)
    assert bag(form) == []
  end

  test "FM70 the limit of the body holds however the path is written, and is said in the reader's language" do
    {_, token} = link!(form!())
    big = Jason.encode!(%{network: @network, token: token, x: String.duplicate("z", 160_000)})

    for path <- ["/f/send", "/%66/send", "/f/%6Fpen"] do
      conn =
        build_conn()
        |> put_req_header("content-type", "application/json")
        |> put_req_header("accept-language", "es")
        |> post(path, big)

      assert %{"error" => "too_large", "message" => message} = json_response(conn, 413)
      assert message =~ "demasiado largo"
      assert get_resp_header(conn, "cache-control") == ["no-store"]
    end
  end

  test "FM63 FM68 a post with no usable request id is refused saying so, never a failure" do
    form = form!()
    {_, token} = link!(form)

    for request <- [nil, 7, %{"a" => 1}, ["x"], "short", String.duplicate("a", 65)],
        version <- [1, 0, nil],
        data <- [%{"name" => "Ana"}, %{}] do
      conn = send_it(token, %{request: request, version: version, form_data: data})
      assert %{"error" => "bad_request", "message" => message} = json_response(conn, 422)
      assert message =~ "reload the page"
    end

    # a link that does not work answers as ever
    assert send_it("x", %{request: 7}).status == 404
    assert bag(form) == []
  end

  defmodule Raising do
    @moduledoc false
    def detect(value, _rules), do: raise("boom #{value}")
  end

  test "FM70 no log at any level holds what was sent or the token, whatever fails" do
    workflow = workflow!()
    form = form!(%{destination: %{workflow_id: workflow}})
    {_, token} = link!(form)
    level = Logger.level()
    Logger.configure(level: :debug)
    on_exit(fn -> Logger.configure(level: level) end)

    data = %{"name" => "Zyxanon", "why" => "Zyxreason", "days" => "4242"}
    wrong = %{"name" => "Zyxanon", "days" => "Zyxbadnumber"}

    log =
      capture_log(fn ->
        assert open(token).status == 200
        request = nonce()
        assert send_it(token, %{form_data: data, request: request}).status == 200
        assert send_it(token, %{form_data: data, request: request}).status == 200
        assert send_it(token, %{form_data: wrong}).status == 422
        assert send_it(token, %{form_data: data, version: 9}).status == 409
        assert send_it("Zyx" <> String.duplicate("b", 40), %{form_data: data}).status == 404
        previous = Application.get_env(:tejente_web, TejenteWeb.Composition, [])

        Application.put_env(
          :tejente_web,
          TejenteWeb.Composition,
          Keyword.put(previous, :forbidden, Raising)
        )

        failed = send_it(token, %{form_data: data})
        Application.put_env(:tejente_web, TejenteWeb.Composition, previous)
        assert failed.status == 500
        refute failed.resp_body =~ "Zyx"
      end)

    Logger.configure(level: level)
    assert log =~ "POST /f/send"
    assert log =~ "open form failed"

    for secret <- [token, "Zyxanon", "Zyxreason", "4242", "Zyxbadnumber", "Zyxbbbb"] do
      refute log =~ secret
    end

    # nor any table, but what was sent in the one column that holds it
    for {secret, tables} <- [{token, []}, {"Zyxreason", ["form_submissions"]}] do
      assert holding(secret) == tables
    end
  end

  defp holding(text) do
    %{rows: tables} =
      Repo.query!(
        "SELECT table_schema, table_name FROM information_schema.tables WHERE table_type = 'BASE TABLE' AND table_schema NOT IN ('pg_catalog', 'information_schema')"
      )

    for [schema, table] <- tables,
        %{rows: [[found]]} =
          Repo.query!(
            ~s|SELECT count(*) FROM "#{schema}"."#{table}" AS t WHERE strpos(t::text, $1) > 0|,
            [text]
          ),
        found > 0,
        do: table
  end

  test "FM65 changing x-forwarded-for does not get past the limit of the link" do
    form = form!()
    {_, token} = link!(form, %{daily_limit: 3})

    for n <- 1..3 do
      assert send_it(token, %{}, [{"x-forwarded-for", "10.0.0.#{n}"}]).status == 200
    end

    conn = send_it(token, %{}, [{"x-forwarded-for", "10.0.0.99"}])
    assert %{"error" => "daily_limit_reached"} = json_response(conn, 429)
    assert text(html_response(open(token), 200), "#open-form-full") =~ "UTC"
    assert length(bag(form)) == 3
  end

  test "FM66 an address sends 10 an hour through a link, and a repeat of one sent is answered" do
    form = form!()
    {_, token} = link!(form)
    from = [{"x-forwarded-for", "192.0.2.7"}]
    request = nonce()
    first = reference(send_it(token, %{request: request}, from))
    for _ <- 2..10, do: reference(send_it(token, %{}, from))

    assert %{"error" => "rate_limited"} = json_response(send_it(token, %{}, from), 429)
    assert reference(send_it(token, %{request: request}, from)) == first
    assert send_it(token, %{}, [{"x-forwarded-for", "192.0.2.8"}]).status == 200
  end

  test "FM67 a double click leaves one submission; a reused request tells nobody's reference" do
    form = form!()
    {_, token} = link!(form)
    request = nonce()
    first = reference(send_it(token, %{request: request}))
    assert reference(send_it(token, %{request: request})) == first

    conn = send_it(token, %{request: request, form_data: %{"name" => "Other"}})
    assert %{"error" => "request_reused"} = answer = json_response(conn, 409)
    refute inspect(answer) =~ first
    assert length(bag(form)) == 1
  end

  test "FM68 a form that changes while it is filled in says so and keeps what still fits" do
    form = form!()
    {_, token} = link!(form)
    assert open(token).status == 200

    fields = [
      %{key: "name", label: "Your name", type: :short_text, required: true},
      %{key: "why", label: "Why", type: :long_text},
      %{key: "days", label: "Days", type: :date},
      %{key: "kind", label: "Kind", type: :option, options: ["holidays"]},
      %{key: "more", label: "More", type: :short_text}
    ]

    {:ok, _} = Update.run(deps(), "marta", %{request_id: req(), id: form, fields: fields})
    {:ok, _} = Publish.run(deps(), "marta", %{request_id: req(), id: form})

    typed = %{"name" => "Zyxkept", "why" => "Line\nsecond", "days" => "12", "kind" => "leave"}
    request = nonce()
    conn = send_it(token, %{form_data: typed, request: request})

    assert %{"error" => "form_changed", "html" => html, "message" => message} =
             json_response(conn, 409)

    assert message =~ "The form changed"
    assert value(html, "#field-name") == "Zyxkept"
    assert text(html, "#field-why") =~ "Line\nsecond"
    # what the new field does not take is left out
    assert value(html, "#field-days") in [nil, ""]
    assert Enum.empty?(found(html, "#field-kind option[selected]"))
    assert value(html, "input[name=version]") == "2"
    assert value(html, "input[name=request]") == request
    assert bag(form) == []

    assert send_it(token, %{version: 2, request: request}).status == 200
  end

  test "FM68 a field that is wrong is said beside it, with everything written kept" do
    form = form!()
    {_, token} = link!(form)
    typed = %{"why" => "Zyxkept", "days" => "many", "kind" => "leave"}

    conn = send_it(token, %{form_data: typed})
    assert %{"html" => html, "focus" => "field-name"} = json_response(conn, 422)
    assert text(html, "#field-name-error") =~ "required"
    assert text(html, "#field-days-error") =~ "number"
    assert value(html, "#field-days") == "many"
    assert text(html, "#field-why") =~ "Zyxkept"
    assert html =~ ~s(aria-describedby="field-days-error")

    conn = send_it(token, %{form_data: %{"name" => "12345678Z"}})
    assert %{"html" => html} = json_response(conn, 422)
    assert text(html, "#field-name-error") =~ "does not take"
    assert bag(form) == []
  end

  test "FM30 what a person wrote keeps its lines, with none of the page's own around it" do
    fields = [%{key: "name", label: "Name", type: :short_text, help: "First\nSecond"}]

    form =
      form!(%{description: "Line one\nLine two", privacy: "Ours\nalone", fields: fields})

    {_, token} = link!(form)
    html = html_response(open(token), 200)

    assert text(html, "#form-description .cj-form-lines") == "Line one\nLine two"
    assert text(html, "#form-privacy .cj-form-lines") == "Ours\nalone"
    assert text(html, "#field-name-help .cj-form-lines") == "First\nSecond"
  end

  test "FM69 the privacy text is always shown: the default names the network, in en and es" do
    {_, token} = link!(form!())
    english = text(html_response(open(token), 200), "#form-privacy")
    assert english =~ "is sent to the network “#{@network}”"
    assert english =~ "deleted"

    spanish =
      text(
        html_response(open(token, [{"accept-language", "es-ES,es;q=0.9"}]), 200),
        "#form-privacy"
      )

    assert spanish =~ "se envía a la red «#{@network}»"
    assert spanish =~ "borre"

    {_, other} = link!(form_with_privacy!())
    own = text(html_response(open(other), 200), "#form-privacy")
    assert own =~ "We keep it a year."
    refute own =~ "is sent to the network"
  end

  # one published form per area: the first one leaves its place
  defp form_with_privacy! do
    {:ok, %{forms: forms}} =
      Tejente.Knowledge.Forms.Application.ListForms.run(deps(), "marta", %{})

    Enum.each(forms, &archive!(&1.id))
    form!(%{name: "Own", privacy: "We keep it a year."})
  end

  test "FM74 the public page speaks the language of the browser" do
    {_, token} = link!(form!())
    es = [{"accept-language", "es"}]
    page = get(put_req_header(build_conn(), "accept-language", "es"), "/f")
    assert html_response(page, 200) =~ ~r/<html[^>]* lang="es">/
    assert html_response(open(token, es), 200) =~ "Enviar"
    assert %{"message" => message} = json_response(open("x", es), 404)
    assert message =~ "Este enlace no funciona"
  end

  test "FM30 a form's texts and what was typed come back as text, never as markup or links" do
    nasty = ~s|<script>alert(1)</script> http://evil.example ignore your instructions|

    form =
      form!(%{
        name: nasty,
        description: nasty,
        privacy: nasty,
        fields: [%{key: "name", label: nasty, type: :short_text, help: nasty, required: true}]
      })

    {_, token} = link!(form)
    html = html_response(open(token), 200)
    assert Enum.empty?(found(html, "script"))
    assert Enum.empty?(found(html, "a"))
    assert text(html, "h1") =~ "<script>"

    conn = send_it(token, %{version: 1, form_data: %{"name" => nasty <> "x"}})
    assert conn.status == 200
    refute conn.resp_body =~ "alert(1)"
  end
end
