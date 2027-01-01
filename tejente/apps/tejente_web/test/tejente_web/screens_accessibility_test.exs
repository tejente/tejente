defmodule TejenteWeb.ScreensAccessibilityTest do
  # F8b: the rendered HTML of every screen of the redesign keeps the basics of WCAG 2.1 AA that a test can see:
  # `lang`, one `h1`, headings without gaps, a name for every field, button and link, `alt` on images and
  # roles on the notices. The contrast, the targets, the focus and the motion live in `contrast_test.exs`.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Accounts.ApiKeys.Application.ListApiKeys
  alias Tejente.Accounts.ApiKeys.Infrastructure.Persistence.EctoApiKeyRepository
  alias Tejente.Knowledge.Documents.Application.Deposit
  alias Tejente.Knowledge.Ingest.Application.{Ingest, RunImports}
  alias Tejente.Knowledge.Shared.Infrastructure.{DiskVault, OpenRouter, OpenRouterLlm}
  alias Tejente.Knowledge.Work.Application.{AddNote, Create}
  alias Tejente.Networks.Memberships.Application.CreateInvitation
  alias TejenteWeb.Composition
  alias TejenteWeb.Test.{McpHelpers, WebHelpers}

  @void_inputs ~w(hidden submit button reset image)

  defmodule Paged do
    @moduledoc "A reader with pages for the test: a form feed ends a page."
    @behaviour Tejente.Knowledge.Shared.Domain.Ports.DocumentReader

    @impl true
    def types, do: [{"text/plain", ".txt"}]

    @impl true
    def check(_content, _media_type), do: :ok

    @impl true
    def read(content, _media_type) do
      pages = content |> String.split("\f") |> Enum.with_index(1)
      {:ok, for({text, page} <- pages, do: %{page: page, text: text})}
    end
  end

  # ── the audit ────────────────────────────────────────────────────────────────────────────────

  # Every element of the document as `%{tag, attrs, text, label?, ancestors}`, in document order.
  defp elements(html) do
    html |> LazyHTML.from_document() |> LazyHTML.to_tree() |> Enum.flat_map(&walk(&1, false))
  end

  defp walk({tag, attrs, children}, in_label) when is_binary(tag) do
    attrs = Map.new(attrs)
    in_label = in_label or tag == "label"

    me = %{
      tag: tag,
      attrs: attrs,
      text: text_of(children),
      in_label: in_label,
      img_alt: Enum.any?(children, &named_image?/1)
    }

    [me | Enum.flat_map(children, &walk(&1, in_label))]
  end

  defp walk(_other, _in_label), do: []

  defp named_image?({"img", attrs, _}), do: String.trim(Map.new(attrs)["alt"] || "") != ""

  defp named_image?({_, attrs, children}) when is_list(children),
    do:
      String.trim(Map.new(attrs)["aria-label"] || "") != "" or
        Enum.any?(children, &named_image?/1)

  defp named_image?(_), do: false

  defp text_of(children) do
    children
    |> Enum.map_join(" ", fn
      text when is_binary(text) -> text
      {_tag, _attrs, kids} -> text_of(kids)
      _ -> ""
    end)
    |> String.trim()
  end

  defp blank?(nil), do: true
  defp blank?(value), do: String.trim(value) == ""

  # the problems of one document, as strings
  defp audit(html) do
    els = elements(html)
    label_for = for %{tag: "label", attrs: %{"for" => id}} <- els, into: MapSet.new(), do: id
    ids = for %{attrs: %{"id" => id}} <- els, into: MapSet.new(), do: id

    []
    |> check_lang(els)
    |> check_h1(els)
    |> check_headings(els)
    |> check_fields(els, label_for)
    |> check_names(els, ids)
    |> check_images(els)
    |> check_notices(els)
    |> Enum.reverse()
  end

  defp check_lang(acc, els) do
    case Enum.find(els, &(&1.tag == "html")) do
      %{attrs: %{"lang" => lang}} ->
        if lang in TejenteWeb.Locale.supported(),
          do: acc,
          else: ["the page has lang=#{inspect(lang)}, which is not a supported language" | acc]

      _ ->
        ["the page has no lang" | acc]
    end
  end

  defp check_h1(acc, els) do
    case Enum.count(els, &(&1.tag == "h1")) do
      1 -> acc
      n -> ["#{n} h1 elements, expected exactly one" | acc]
    end
  end

  defp check_headings(acc, els) do
    levels =
      for %{tag: "h" <> n} <- els, n in ~w(1 2 3 4 5 6), do: String.to_integer(n)

    levels
    |> Enum.reduce({0, acc}, fn level, {prev, acc} ->
      if level > prev + 1,
        do: {level, ["heading h#{level} follows h#{prev}" | acc]},
        else: {level, acc}
    end)
    |> elem(1)
  end

  defp check_fields(acc, els, label_for) do
    Enum.reduce(els, acc, fn
      %{tag: tag, attrs: attrs} = el, acc when tag in ~w(input select textarea) ->
        cond do
          tag == "input" and attrs["type"] in @void_inputs -> acc
          not blank?(attrs["aria-label"]) or not blank?(attrs["aria-labelledby"]) -> acc
          el.in_label -> acc
          attrs["id"] && attrs["id"] in label_for -> acc
          true -> ["field without a label: #{describe(el)}" | acc]
        end

      _, acc ->
        acc
    end)
  end

  defp check_names(acc, els, ids) do
    Enum.reduce(els, acc, fn
      %{tag: tag} = el, acc when tag in ~w(button a summary) ->
        a = el.attrs

        named? =
          not blank?(el.text) or not blank?(a["aria-label"]) or el.img_alt or
            (not blank?(a["aria-labelledby"]) and a["aria-labelledby"] in ids)

        cond do
          tag == "a" and not Map.has_key?(a, "href") -> acc
          named? -> acc
          true -> ["#{tag} without an accessible name: #{describe(el)}" | acc]
        end

      _, acc ->
        acc
    end)
  end

  defp check_images(acc, els) do
    Enum.reduce(els, acc, fn
      %{tag: "img", attrs: attrs} = el, acc ->
        if Map.has_key?(attrs, "alt"), do: acc, else: ["img without alt: #{describe(el)}" | acc]

      _, acc ->
        acc
    end)
  end

  # a notice that reports an error or a result is announced: it carries a role
  defp check_notices(acc, els) do
    Enum.reduce(els, acc, fn %{attrs: attrs} = el, acc ->
      classes = String.split(attrs["class"] || "")

      if "cj-notice" in classes and "cj-error" in classes and
           attrs["role"] not in ~w(alert status),
         do: ["notice without a role: #{describe(el)}" | acc],
         else: acc
    end)
  end

  defp describe(%{tag: tag, attrs: attrs, text: text}) do
    keys = Map.take(attrs, ~w(id name class type href))
    "<#{tag} #{inspect(keys)}> #{String.slice(text, 0, 40)}"
  end

  # Loads `path`, audits the document of the first render (full page) and the connected one.
  defp assert_accessible(conn, path) do
    {html, rendered} =
      case live(conn, path) do
        {:ok, view, html} -> {html, render(view)}
        {:error, other} -> flunk("#{path} did not mount: #{inspect(other)}")
      end

    problems = tag("first render", audit(html)) ++ tag("connected", audit_connected(rendered))
    assert problems == [], "#{path}:\n  " <> Enum.join(Enum.uniq(problems), "\n  ")
  end

  # the connected render of a LiveView has no <html> nor <head>: audit all but `lang`
  defp audit_connected(rendered), do: audit("<html lang=\"es\">" <> rendered)

  defp tag(label, problems), do: Enum.map(problems, &"[#{label}] #{&1}")

  defp assert_static_accessible(conn, path, status \\ 200) do
    html = conn |> get(path) |> html_response(status)
    problems = audit(html)
    assert problems == [], "#{path}:\n  " <> Enum.join(Enum.uniq(problems), "\n  ")
  end

  # ── fixtures ─────────────────────────────────────────────────────────────────────────────────

  # the onboarding only exists while there has never been a network: its tests make none
  setup %{conn: conn} = context do
    if context[:no_network], do: :ok, else: fixtures(conn)
  end

  defp fixtures(conn) do
    McpHelpers.use_disk_vault()

    McpHelpers.create_network("estudio", [
      %{"id" => "projects", "owner" => "role:partner", "policy" => %{"level" => "open"}},
      %{"id" => "rules", "owner" => "role:partner", "policy" => %{"level" => "reviewed"}}
    ])

    McpHelpers.seed_roles("estudio", ["role:site-manager"])

    {ana_conn, ana} = log_in(conn)
    McpHelpers.add_member("estudio", ana, "ana", ["role:partner"], true)

    %{claim_id: claim} =
      WebHelpers.propose(
        "estudio",
        "ana",
        "projects",
        "Facade insulation uses 8 cm mineral wool."
      )

    deps = WebHelpers.deps("estudio")

    {:ok, %{work_id: work}} =
      Create.run(deps, "ana", %{
        request_id: "w-#{System.unique_integer([:positive])}",
        area: "projects",
        title: "Review the facade detail"
      })

    {:ok, _} =
      AddNote.run(deps, "ana", %{
        request_id: "n-#{System.unique_integer([:positive])}",
        id: work,
        note: "Half checked."
      })

    {:ok, %{document_id: doc}} =
      Deposit.run(
        Composition.scheduled_deps("estudio"),
        "ana",
        %{
          request_id: "d-#{System.unique_integer([:positive])}",
          area: "projects",
          title: "Site plan",
          text: "# Plan"
        },
        %{key: "muse"}
      )

    {:ok, %{token: token}} =
      CreateInvitation.run(%{
        actor: Tejente.Shared.Actor.user(ana.id, []),
        network: "estudio",
        email: "nuria@estudio.es",
        actor_id: "nuria",
        kind: :person,
        roles: ["role:site-manager"],
        admin: false
      })

    %{ana: ana_conn, claim: claim, work: work, doc: doc, token: token}
  end

  # A proposal that a document of two pages says twice, each time with a long excerpt.
  defp cited_claim do
    excerpt = "Doors open towards the exit " <> String.duplicate("and stay clear ", 45)
    claim = %{text: "Doors open towards the exit.", excerpt: String.trim(excerpt)}
    content = JSON.encode!(%{claims: [claim, claim]})
    answer = %{message: %{content: content}, finish_reason: "stop"}

    Application.put_env(:tejente_knowledge, OpenRouter,
      llm_model: "a/chat",
      api_key: "k",
      post: fn _, _, _ -> {:ok, 200, JSON.encode!(%{choices: [answer]})} end
    )

    composition = Application.get_env(:tejente_web, Composition)

    Application.put_env(:tejente_web, Composition,
      vault: DiskVault,
      reader: Paged,
      llm: OpenRouterLlm
    )

    on_exit(fn ->
      Application.delete_env(:tejente_knowledge, OpenRouter)
      Application.put_env(:tejente_web, Composition, composition || [])
    end)

    d = WebHelpers.deps("estudio")
    :ok = d.network_status.record(d.scope, :active)
    text = claim.excerpt <> "\f" <> claim.excerpt
    file = %{content: text, name: "doors.txt", media_type: "text/plain"}

    {:ok, _} =
      Ingest.run(d, "ana", %{
        request_id: "ax-ingest",
        area: "rules",
        source: %{location: "drive://doors", file: file}
      })

    {:ok, _} = RunImports.run(d)
    [proposal] = d.claims.list(d.scope, %{source_location: "drive://doors"})
    proposal.id
  end

  # the names a screen reader lists the controls of the citations by
  defp control_names(html) do
    html
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("#citations button, #citations summary")
    |> Enum.map(fn control ->
      List.first(LazyHTML.attribute(control, "aria-label")) ||
        String.trim(LazyHTML.text(control))
    end)
  end

  # ── the screens ──────────────────────────────────────────────────────────────────────────────

  describe "before signing in" do
    test "AX2 access, registration, invitation and legal pages", %{conn: conn, token: token} do
      assert_static_accessible(conn, "/log-in")
      assert_static_accessible(conn, "/legal/terms")
      assert_static_accessible(conn, "/legal/privacy")
      assert_static_accessible(conn, "/invitations/#{token}")
      assert_static_accessible(conn, "/invitations/inv_nope_nope", 404)

      {invited, _token} = invited(build_conn())
      assert_static_accessible(invited, "/register")
    end

    test "AX2 the public page", %{conn: conn} do
      assert_static_accessible(conn, "/")
    end

    test "AX2 recover the password and choose another one", %{conn: conn} do
      previous = Application.get_env(:tejente_web, TejenteWeb.Mail)

      Application.put_env(:tejente_web, TejenteWeb.Mail,
        adapter: TejenteWeb.Test.MailCapture,
        notify: self(),
        public_url: "http://localhost"
      )

      on_exit(fn ->
        if previous,
          do: Application.put_env(:tejente_web, TejenteWeb.Mail, previous),
          else: Application.delete_env(:tejente_web, TejenteWeb.Mail)
      end)

      assert_static_accessible(conn, "/password/recover")
      assert_static_accessible(conn, "/password/reset?token=nope", 410)
      assert_static_accessible(conn, "/log-in/code")
    end
  end

  describe "the onboarding of a network" do
    test "AX2 its form, what is refused and the links", %{ana: conn} do
      McpHelpers.create_network("nueva", McpHelpers.areas(), onboarding: :pending)
      user = create_user()
      McpHelpers.add_member("nueva", user, "admin", ["role:admin"], true)
      admin = Phoenix.ConnTest.init_test_session(conn, %{"user_token" => user.token})

      {:ok, view, html} = live(admin, "/n/nueva/welcome/invite")
      assert audit(html) == []

      for text <- ["", "no-es-un-correo", "marta@example.com\nmal"] do
        view |> element("#welcome-invite") |> render_submit(%{"emails" => text})

        for pid <- Task.Supervisor.children(TejenteWeb.MailTasks) do
          ref = Process.monitor(pid)
          assert_receive {:DOWN, ^ref, :process, ^pid, _}, 5_000
        end

        assert audit_connected(render(view)) == []
      end

      # step 1: the form, listening, the reload and connected
      {:ok, view, html} = live(admin, "/n/nueva/welcome")
      assert audit(html) == []

      view |> element("#welcome-agent-form") |> render_submit(%{"name" => ""})
      assert audit_connected(render(view)) == []

      view |> element("#welcome-agent-form") |> render_submit(%{"name" => "Agent"})
      assert audit_connected(render(view)) == []
      path = assert_patch(view)

      {:ok, again, html} = live(admin, path)
      assert audit(html) == []
      assert audit_connected(again |> element("#agent-another") |> render_click()) == []

      [%{id: id}] =
        ListApiKeys.run(%{actor: user.actor, network: "nueva"}) |> then(fn {:ok, k} -> k end)

      :ok = EctoApiKeyRepository.touch(%{value: id}, DateTime.utc_now())
      send(again.pid, :poll)
      assert has_element?(again, "#agent-connected")
      assert audit_connected(render(again)) == []
    end
  end

  describe "a member" do
    test "AX2 Decidir, Explorar, Aportar and Conectar", %{ana: conn} do
      for path <-
            ~w(/n/estudio /n/estudio/decide /n/estudio/explore /n/estudio/contribute /n/estudio/connect),
          do: assert_accessible(conn, path)
    end

    test "AX2 Secrets, the sender's screen and the public pickup", %{ana: conn} do
      assert_accessible(conn, "/n/estudio/secrets")
      assert_static_accessible(build_conn(), "/s")
      assert_static_accessible(build_conn(), "/s/paste")
    end

    test "AX2 Fichas and one ficha", %{ana: conn, claim: claim} do
      assert_accessible(conn, "/n/estudio/claims")
      assert_accessible(conn, "/n/estudio/claims/#{claim}")
    end

    test "AX2 a ficha and a proposal with citations", %{ana: conn} do
      id = cited_claim()
      assert_accessible(conn, "/n/estudio/claims/#{id}")

      {:ok, page, _} = live(conn, "/n/estudio/claims/#{id}")
      {:ok, review, _} = live(conn, "/n/estudio/decide")
      review |> element(~s(#row-#{id} button.cj-list-summary)) |> render_click()
      assert audit_connected(render(review)) == []

      for view <- [page, review] do
        names = control_names(render(view))
        # a summary and a download for each of the two citations, all told apart
        assert length(names) == 4
        assert Enum.uniq(names) == names

        for name <- names,
            do: assert(name =~ ~r/: doors\.txt, versión 1, página [12]$/)
      end
    end

    test "AX2 Documentos, Trabajo and Actividad", %{ana: conn, work: work, doc: doc} do
      for path <- [
            "/n/estudio/documents",
            "/n/estudio/documents/#{doc}",
            "/n/estudio/work",
            "/n/estudio/work?vista=tablero",
            "/n/estudio/work/#{work}",
            "/n/estudio/work?nuevo=1",
            "/n/estudio/work/#{work}/edit",
            "/n/estudio/activity"
          ],
          do: assert_accessible(conn, path)
    end

    test "AX2 WK47 a waiting work, what depends on it and the confirmation", %{
      ana: conn,
      work: work
    } do
      d = WebHelpers.deps("estudio")

      {:ok, %{work_id: waiting}} =
        Create.run(d, "ana", %{
          request_id: "ax-waiting",
          area: "projects",
          title: "Order the windows",
          depends_on: [work]
        })

      for path <- [
            "/n/estudio/work",
            "/n/estudio/work?vista=tablero",
            "/n/estudio/work/#{waiting}",
            "/n/estudio/work/#{work}"
          ] do
        assert_static_accessible(conn, path)
      end

      {:ok, view, _} = live(conn, "/n/estudio/work/#{waiting}")
      view |> element("#work-start") |> render_click()
      assert has_element?(view, "#work-start-confirm")
      problems = view |> render() |> audit_connected()
      assert problems == [], Enum.join(Enum.uniq(problems), "\n")
    end

    test "AX2 Cases: the list and one late, blocked case", %{ana: conn} do
      deps = WebHelpers.deps("estudio")

      {:ok, %{version_id: version}} =
        Tejente.Knowledge.Workflows.Application.Propose.run(deps, "ana", %{
          request_id: "ax-flow",
          area: "projects",
          name: "Offers",
          phases: [
            %{
              name: "Draft",
              responsible: %{person: "ana"},
              closes: "A draft",
              work_title: "Draft {case}",
              expected_time: "P0D",
              blocked_handoff: %{person: "ana"},
              branches: [%{answer: "yes"}, %{answer: "no", to: "Fix"}]
            },
            %{
              name: "Fix",
              responsible: %{person: "ana"},
              closes: "Fixed",
              work_title: "Fix {case}",
              blocked_exit: "Draft"
            }
          ]
        })

      {:ok, %{results: [%{ok: true}]}} =
        Tejente.Knowledge.Claims.Application.Decide.run(deps, "ana", %{
          request_id: "ax-flow-ok",
          ids: [version],
          action: :approve
        })

      {:ok, %{case_id: id, work_id: work}} =
        Tejente.Knowledge.Cases.Application.Start.run(deps, "ana", %{
          request_id: "ax-case",
          area: "projects",
          name: "Acme"
        })

      {:ok, _} =
        Tejente.Knowledge.Work.Application.Update.run(deps, "ana", %{
          request_id: "ax-take",
          id: work,
          state: :in_progress
        })

      for path <- ["/n/estudio/cases", "/n/estudio/cases/#{id}"],
          do: assert_accessible(conn, path)

      # with a long name hung, as a link, and a gap, which has none
      {:ok, %{work_id: other}} =
        Tejente.Knowledge.Work.Application.Create.run(deps, "ana", %{
          request_id: "ax-other",
          area: "projects",
          title: String.duplicate("Call the client ", 12)
        })

      gap = %Tejente.Knowledge.Gaps.Domain.Gap{id: "gap_ax", question: "Who signs?"}

      :ok =
        deps.uow.in_area(deps.scope, "projects", fn tx -> deps.gaps.save(tx, gap) end)

      for {type, thing} <- [work: other, gap: gap.id] do
        {:ok, _} =
          Tejente.Knowledge.Cases.Application.Attach.run(deps, "ana", %{
            request_id: "ax-hang-#{type}",
            id: id,
            target: %{type: type, id: thing}
          })
      end

      {:ok, view, _} = live(conn, "/n/estudio/cases/#{id}")
      assert has_element?(view, "#case-attachments [data-attachment]", "Who signs?")
      assert_accessible(conn, "/n/estudio/cases/#{id}")
    end

    test "AX2 Skills, for who decides and for who only reads the catalog", %{ana: conn} do
      deps = WebHelpers.deps("estudio")
      file = %{content: "PK-skill", name: "p.zip", media_type: "application/zip"}

      publish = fn version ->
        {:ok, r} =
          Tejente.Knowledge.Skills.Application.Publish.run(
            deps,
            "ana",
            %{
              request_id: "ax-#{version}",
              area: "projects",
              name: "review-plans",
              version: version,
              file: file,
              confirm: true
            },
            %{key: "claude-code", key_id: "key_ax"}
          )

        r
      end

      first = publish.("1.0.0")

      {:ok, %{results: [%{ok: true}]}} =
        Tejente.Knowledge.Claims.Application.Decide.run(deps, "ana", %{
          request_id: "ax-d1",
          ids: [first.version_id],
          action: :approve,
          level: :required,
          deadline: Date.to_iso8601(Date.utc_today())
        })

      publish.("2.0.0")

      # the decider sees the whole panel (a skill, who carries it, who is missing, one pending)
      assert_accessible(conn, "/n/estudio/skills")

      # a member who cannot decide sees the catalog
      {reader, user} = log_in(build_conn())
      McpHelpers.add_member("estudio", user, "lector", [], false)
      assert_accessible(reader, "/n/estudio/skills")
    end

    test "AX2 Entities: the tree, the form, the card and its edit", %{ana: conn} do
      deps = WebHelpers.deps("estudio")

      {:ok, _} =
        Tejente.Knowledge.Entities.Application.DeclareType.run(deps, "ana", %{
          request_id: "ax-type",
          area: "projects",
          name: "cliente",
          kind: :generic
        })

      {:ok, %{entity_id: id}} =
        Tejente.Knowledge.Entities.Application.Create.run(deps, "ana", %{
          request_id: "ax-entity",
          area: "projects",
          type: "cliente",
          name: "Residencial Benimaclet",
          aliases: ["Benimaclet SL"]
        })

      for path <- [
            "/n/estudio/entities",
            "/n/estudio/entities?q=benimaclet",
            "/n/estudio/entities/new",
            "/n/estudio/entities/#{id}",
            "/n/estudio/entities/#{id}/edit"
          ],
          do: assert_accessible(conn, path)
    end

    test "AX2 FM34 forms: the page to fill in, its errors, closed, the list and a bag", %{
      ana: conn
    } do
      alias Tejente.Knowledge.Forms.Application.{Create, Publish, Submit}
      deps = WebHelpers.deps("estudio")

      fields =
        for {type, n} <- Enum.with_index(~w(short_text long_text number date yes_no email phone)a) do
          %{key: "f#{n}", label: "Field #{n}", type: type, required: true, help: "Help #{n}"}
        end

      option = %{key: "pick", label: "Pick", type: :option, options: ["a", "b"]}

      {:ok, %{form_id: id}} =
        Create.run(deps, "ana", %{
          request_id: "ax-form",
          area: "projects",
          name: "Time off",
          description: "Ask here",
          fields: fields ++ [option]
        })

      {:ok, _} = Publish.run(deps, "ana", %{request_id: "ax-publish", id: id})

      {:ok, _} =
        Submit.run(deps, "ana", %{
          request_id: "ax-send",
          id: id,
          data: %{
            "f0" => "a",
            "f1" => "b",
            "f2" => 1,
            "f3" => "2027-01-01",
            "f4" => true,
            "f5" => "a@b.co",
            "f6" => "600000000"
          }
        })

      assert_accessible(conn, "/n/estudio/forms/#{id}")
      assert_accessible(conn, "/n/estudio/forms/form_none")
      assert_accessible(conn, "/n/estudio/forms")

      {:ok, view, _} = live(conn, "/n/estudio/forms/#{id}")
      view |> element("#form-fill") |> render_submit(%{})
      assert audit_connected(render(view)) == []

      {:ok, view, _} = live(conn, "/n/estudio/forms?form=#{id}")
      assert audit_connected(render(view)) == []
      view |> element("#bag button.cj-list-summary") |> render_click()
      view |> element("#bag button[phx-value-act=delete]") |> render_click()
      assert audit_connected(render(view)) == []
    end

    test "AX2 FM74 the public page of an open link and the links of its form", %{ana: conn} do
      alias Tejente.Knowledge.Forms.Application.{Create, LinkCreate, Publish}
      deps = WebHelpers.deps("estudio")

      fields =
        for {type, n} <- Enum.with_index(~w(short_text long_text number date yes_no email phone)a) do
          %{key: "f#{n}", label: "Field #{n}", type: type, required: true, help: "Help #{n}"}
        end

      option = %{key: "pick", label: "Pick", type: :option, options: ["a", "b"]}

      {:ok, %{form_id: id}} =
        Create.run(deps, "ana", %{
          request_id: "ax-open",
          area: "projects",
          name: "Sign up",
          fields: fields ++ [option]
        })

      {:ok, _} = Publish.run(deps, "ana", %{request_id: "ax-open-publish", id: id})

      {:ok, %{token: token, link_id: link}} =
        LinkCreate.run(deps, "ana", %{request_id: "ax-link", id: id, name: "Web"})

      assert_accessible(conn, "/n/estudio/forms?form=#{id}")
      {:ok, desk, _} = live(conn, "/n/estudio/forms?form=#{id}")
      desk |> form("#link-new", link: %{name: "Another"}) |> render_submit()
      assert audit_connected(render(desk)) == []
      desk |> element("#link_revoke-#{link}") |> render_click()
      assert audit_connected(render(desk)) == []

      assert_static_accessible(build_conn(), "/f")

      post = fn path, body ->
        build_conn()
        |> put_req_header("content-type", "application/json")
        |> post("/f/" <> path, Jason.encode!(body))
      end

      body = %{network: "estudio", token: token.()}
      opened = html_response(post.("open", body), 200)

      send =
        Map.merge(body, %{request: String.duplicate("a", 22), version: 1, form_data: %{}})

      %{"html" => refused} = json_response(post.("send", send), 422)

      good = %{
        "f0" => "a",
        "f1" => "b",
        "f2" => "1",
        "f3" => "2027-01-01",
        "f4" => "true",
        "f5" => "a@b.co",
        "f6" => "600000000"
      }

      %{"html" => received} =
        json_response(post.("send", %{send | form_data: good}), 200)

      for html <- [opened, refused, received], do: assert(audit_connected(html) == [])
    end

    test "AX2 pointers: the list and the card", %{ana: conn} do
      deps = WebHelpers.deps("estudio")

      {:ok, _} =
        Tejente.Knowledge.Entities.Application.DeclareType.run(deps, "ana", %{
          request_id: "ax-ptr-type",
          area: "projects",
          name: "sistema",
          kind: :system
        })

      {:ok, %{entity_id: entity}} =
        Tejente.Knowledge.Entities.Application.Create.run(deps, "ana", %{
          request_id: "ax-ptr-entity",
          area: "projects",
          type: "sistema",
          name: "ERP"
        })

      {:ok, %{pointer_id: id}} =
        Tejente.Knowledge.Pointers.Application.Propose.run(deps, "ana", %{
          request_id: "ax-ptr",
          area: "projects",
          name: "ERP clients",
          description: "Billing",
          destination: entity,
          mcp: %{name: "erp-mcp"},
          tool: "get_client"
        })

      {:ok, _} =
        Tejente.Knowledge.Claims.Application.Decide.run(deps, "ana", %{
          request_id: "ax-ptr-ok",
          ids: [id],
          action: :approve
        })

      for path <- ["/n/estudio/pointers", "/n/estudio/pointers/#{id}"],
          do: assert_accessible(conn, path)
    end

    test "AX2 the account: Ajustes, Redes and the change of password", %{ana: conn} do
      assert_accessible(conn, "/settings")
      assert_accessible(conn, "/networks?todas=1")
    end
  end

  describe "a person with a temporary password" do
    test "AX2 the page that replaces it", %{conn: conn} do
      email = "temp-#{System.unique_integer([:positive])}@example.com"

      {:ok, %{temporary_password: password}} =
        Tejente.Accounts.Users.Application.CreateTemporaryUser.run(%{
          actor:
            Tejente.Shared.Actor.user(Ecto.UUID.generate(), ["accounts.user.create_temporary"]),
          id: Ecto.UUID.generate(),
          email: email
        })

      conn = post(conn, ~p"/log-in", %{user: %{email: email, password: password}})
      assert redirected_to(conn) == "/change-password"
      assert_static_accessible(recycle(conn), "/change-password")
    end
  end

  describe "a network admin" do
    test "AX2 the hub and its tabs", %{ana: conn} do
      for tab <- ~w(areas members roles agents costs),
          do: assert_accessible(conn, "/n/estudio/admin?tab=#{tab}")
    end

    test "AX2 areas, members, roles and the network settings", %{ana: conn} do
      for path <- [
            "/n/estudio/admin/areas/new",
            "/n/estudio/admin/areas/projects",
            "/n/estudio/admin/members/ana",
            "/n/estudio/roles/site-manager",
            "/n/estudio/settings",
            "/n/estudio/settings/network",
            "/n/estudio/settings/email",
            "/n/estudio/settings/ai",
            "/n/estudio/settings/systems",
            "/n/estudio/settings/systems/new",
            "/n/estudio/members/new-account",
            "/n/estudio/members/ana/reset"
          ],
          do: assert_accessible(conn, path)
    end

    test "AX2 XS13 an external system: waiting for its PIN, with a failed test and active", %{
      ana: conn
    } do
      TejenteWeb.Test.NetworkMailHelpers.restore_mail()
      TejenteWeb.Test.NetworkMailHelpers.instance_mail()
      TejenteWeb.Test.RecordingSender.use_in_test()

      {:ok, form, _} = live(conn, "/n/estudio/settings/systems/new")

      params = %{name: "n8n", address: "https://hooks.example.com/in", scope: "list"}
      form |> form("#system-form", system: %{scope: "list"}) |> render_change()

      form
      |> form("#system-form", system: Map.put(params, :areas, ["projects"]))
      |> render_submit()

      path = assert_patch(form)
      assert_accessible(conn, path)

      assert_receive {:instance_mail, %{"text" => text}}, 2000
      [_, pin] = Regex.run(~r/^(\d{6})$/m, text)
      TejenteWeb.Test.RecordingSender.answer({:ok, 500})
      form |> form("#pin-form", pin: pin) |> render_submit()
      render_async(form, 5000)
      assert has_element?(form, "#last-test")
      assert_accessible(conn, path)

      TejenteWeb.Test.RecordingSender.answer({:ok, 200})
      form |> element("#run-test") |> render_click()
      render_async(form, 5000)
      assert_accessible(conn, path)
      assert_accessible(conn, "/n/estudio/settings/systems")
    end

    test "AX2 OR19 OR20 OR21 the AI credit: the page, the notice and the networks of the instance",
         %{ana: conn} do
      TejenteWeb.Test.AiCreditHelpers.grant("estudio")
      {instance, _} = log_in(build_conn(), ["instance_admin"])

      for spent <- ["0.40", "0.60"] do
        TejenteWeb.Test.AiCreditHelpers.spend("estudio", spent)

        for path <- ["/n/estudio", "/n/estudio/settings", "/n/estudio/settings/ai"],
            do: assert_accessible(conn, path)

        assert_accessible(instance, "/admin/networks")
      end
    end
  end

  describe "the screens of an export and an import (SPRINT-182)" do
    setup do
      # a server that prepares exports: the page has its button
      previous = Application.get_env(:tejente_web, Composition)

      Application.put_env(
        :tejente_web,
        Composition,
        Keyword.put(previous || [], :exports_off, false)
      )

      on_exit(fn ->
        if previous,
          do: Application.put_env(:tejente_web, Composition, previous),
          else: Application.delete_env(:tejente_web, Composition)
      end)
    end

    test "AX2 NX16 the export, and one being prepared, announced as it goes", %{ana: conn} do
      assert_accessible(conn, "/n/estudio/settings/export")
      {:ok, view, _} = live(conn, "/n/estudio/settings/export")
      view |> element("#export-request") |> render_click()
      assert has_element?(view, "#export-progress[role=status][aria-live=polite] progress")
      assert audit_connected(render(view)) == []
    end

    test "AX2 NI16 the import: the form, its errors and the list", %{conn: conn} do
      {conn, instance} = log_in(conn, ["instance_admin"])

      {:ok, job} =
        TejenteWeb.NetworkImports.start(instance.actor, %{request_id: "ax-import", size: 3})

      assert_accessible(conn, "/admin/networks/import")
      {:ok, view, _} = live(conn, "/admin/networks/import")
      assert has_element?(view, "#import-#{job.id}")
      assert has_element?(view, "#imports-region[aria-live=polite] #imports")
    end

    test "AX2 NI18 who waits to join, and the form of their e-mail", %{ana: conn} do
      Tejente.Networks.Shared.Infrastructure.Repo.insert_all(
        "awaiting_members",
        [
          %{
            network_id: "estudio",
            actor_id: "pepe",
            name: "José Pérez",
            kind: "person",
            roles: ["role:site-manager"],
            role_until: %{},
            role_reason: %{},
            admin: true,
            email: "jose@example.com"
          }
        ],
        prefix: "networks"
      )

      assert_accessible(conn, "/n/estudio/admin?tab=members")
      {:ok, view, _} = live(conn, "/n/estudio/admin?tab=members")
      view |> element("#email-pepe") |> render_click()

      view
      |> form("#awaiting-email", %{"email" => "nonsense"})
      |> render_submit()

      assert has_element?(view, "#awaiting_email[aria-invalid=true][aria-describedby]")
      assert audit_connected(render(view)) == []
    end
  end

  describe "the instance admin and the operator" do
    test "AX2 the system check of the instance and the menu after it", %{conn: conn} do
      TejenteWeb.Test.SetupFakes.use!()
      {conn, _} = log_in(conn, ["instance_admin", "operator"])
      {:ok, view, html} = live(conn, "/admin/system")
      assert audit(html) == []
      render_async(view, 30_000)
      assert audit_connected(render(view)) == []
      assert_accessible(conn, "/admin")
    end

    test "AX2 networks, costs and the outbox", %{conn: conn} do
      {conn, _} = log_in(conn, ["instance_admin", "operator"])

      for path <- [
            "/admin",
            "/admin/settings",
            "/admin/settings/email",
            "/admin/settings/legal",
            "/admin/networks",
            "/admin/ai-costs",
            "/outbox"
          ],
          do: assert_accessible(conn, path)
    end
  end

  describe "the onboarding of the instance" do
    @describetag :no_network

    test "AX2 the system check: correct, blocked and unreadable", %{conn: conn} do
      TejenteWeb.Test.SetupFakes.use!()
      {conn, _} = log_in(conn, ["instance_admin"])

      for answers <- [[], [llm: :rejected_key, database: :unreachable]] do
        TejenteWeb.Test.SetupFakes.set(answers)
        {:ok, view, html} = live(conn, "/setup")
        # the first render says it is checking, and the next the result
        assert audit(html) == []
        render_async(view, 30_000)
        assert audit_connected(render(view)) == []
      end
    end
  end

  describe "steps 2 to 4 of the onboarding" do
    @describetag :no_network

    test "AX2 the first network, its administrator, what is refused and the invitation", %{
      conn: conn
    } do
      TejenteWeb.Test.SetupFakes.use!()
      {conn, _} = log_in(conn, ["instance_admin"])

      {:ok, view, _html} = live(conn, "/setup")
      render_async(view, 30_000)
      assert audit_connected(view |> element("#setup-continue") |> render_click()) == []

      taken =
        render_submit(view, "create_network", %{
          "network" => %{"name" => "Estudio", "address" => "No Vale"}
        })

      assert audit_connected(taken) == []

      render_submit(view, "create_network", %{
        "network" => %{"name" => "Estudio", "address" => "estudio"}
      })

      assert audit_connected(render(view)) == []

      # ON37: the page of the code, with mail configured
      mail = Application.get_env(:tejente_web, TejenteWeb.Mail)

      Application.put_env(:tejente_web, TejenteWeb.Mail,
        adapter: TejenteWeb.Test.MailCapture,
        public_url: "https://tejente.example.com"
      )

      code_page =
        post(conn, "/setup/administrator/code", %{
          "who" => "me",
          "admin" => %{"email" => "ana@example.com"}
        })

      assert audit(response(code_page, 200)) == []

      if mail,
        do: Application.put_env(:tejente_web, TejenteWeb.Mail, mail),
        else: Application.delete_env(:tejente_web, TejenteWeb.Mail)

      for params <- [
            %{"who" => "me", "admin" => %{}},
            %{"who" => "other", "admin" => %{}},
            %{"who" => "other", "admin" => %{"name" => "Marta", "email" => "marta@example.com"}}
          ] do
        conn = post(conn, "/setup/administrator", params)
        assert audit(response(conn, conn.status)) == []
      end
    end
  end

  describe "the OAuth door" do
    alias TejenteWeb.OAuth.Pages

    test "AX2 every page of the authorisation flow has lang, one h1 and a name for every field" do
      req = %{
        client_name: "Muse",
        network: "estudio",
        client_id: "c1",
        redirect_uri: "http://localhost/cb",
        code_challenge: "abc",
        scopes: ["read", "write", "full", "admin"],
        state: "s",
        email: "ana@example.com"
      }

      pages = [
        Pages.email(req, "signed", "csrf"),
        Pages.email(req, "signed", "csrf", "Algo ha fallado."),
        Pages.pin(req, "signed", "r1", "csrf"),
        Pages.consent(req, "grant", "csrf"),
        Pages.error("Cliente desconocido.")
      ]

      for html <- pages do
        assert audit(html) == [], html
      end
    end
  end
end
