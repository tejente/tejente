defmodule TejenteWeb.InboxLiveTest do
  # WB9: Decidir (mock-ups Bandeja and BandejaMovil).
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Knowledge.AccessRequests.Domain.AccessRequest
  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Disputes.Application.Dispute
  alias TejenteWeb.Test.WebHelpers

  # A weak search as the core records it after ADR-036 (search found something, not an answer).
  defp weak_search(network, actor, question, claim_id, area) do
    d = WebHelpers.deps(network)

    :ok =
      d.usage.record(d.scope, %{
        at: DateTime.utc_now(),
        actor: actor,
        question: question,
        areas: [area],
        answered: false,
        outcome: :weak,
        result_ids: [],
        vector: List.duplicate(0.05, 64),
        vector_model: d.embedder.model(d.scope),
        candidates: [%{id: claim_id, score: 0.4}]
      })
  end

  # Rows open in place: the detail and its buttons exist only in the open row (DQ3).
  defp open(view, id) do
    view |> element(~s(#row-#{id} button.cj-list-summary)) |> render_click()
    view
  end

  setup %{conn: conn} do
    ctx = WebHelpers.network_with_members(conn, "estudio")

    one =
      WebHelpers.propose("estudio", "ana", "rules", "Facades in zone B use 8 cm of mineral wool.")

    two =
      WebHelpers.propose("estudio", "ana", "rules", "Roofs in zone B use 12 cm of mineral wool.")

    %{claim_id: live} =
      WebHelpers.propose("estudio", "marta", "projects", "The Benimaclet site opens at 7:30.")

    {:ok, %{dispute_id: dispute}} =
      Dispute.run(WebHelpers.deps("estudio"), "ana", %{
        request_id: "disp-1-aaaa",
        id: live,
        type: :doubtful,
        reason: "The site opens at 8:00 now."
      })

    ctx
    |> Map.merge(%{one: one.claim_id, two: two.claim_id, live: live, dispute: dispute})
    |> Map.put(:owner, WebHelpers.owner_conn("estudio", "marta"))
  end

  test "WB9 the owner sees proposals, disputes and the nav counter", %{owner: owner} do
    {:ok, view, _html} = live(owner, "/n/estudio/decide")
    assert has_element?(view, "#net-section .cj-count", "3")
    assert has_element?(view, "[data-proposal]", "8 cm of mineral wool")
    assert has_element?(view, "[data-proposal]", "12 cm of mineral wool")
    assert has_element?(view, "[data-dispute]", "Benimaclet site opens")
    [dispute] = Regex.run(~r/data-dispute="([^"]+)"/, render(view), capture: :all_but_first)
    assert has_element?(open(view, dispute), "[data-dispute]", "The site opens at 8:00 now.")
  end

  test "AR3 a pending access request shows on the screen, with nothing to decide it there", %{
    owner: owner
  } do
    d = WebHelpers.deps("estudio")

    {:ok, request} =
      AccessRequest.new(
        %{id: "areq_web1", area: "rules", requester: "ana", reason: "To check the facades."},
        DateTime.utc_now()
      )

    d.uow.in_area(d.scope, "rules", &d.access_requests.save_request(&1, request))

    {:ok, view, _} = live(owner, "/n/estudio/decide")
    assert has_element?(view, "[data-access=areq_web1]", "To check the facades.")
    open(view, "areq_web1")
    assert render(view) =~ "Decídelo desde tu agente"
    refute has_element?(view, "#approve-areq_web1")
  end

  test "WB9 approving a proposal publishes it and rejecting needs a reason", %{
    owner: owner,
    one: one,
    two: two
  } do
    {:ok, view, _} = live(owner, "/n/estudio/decide")

    view |> open(one) |> element(~s(#approve-#{one})) |> render_click()
    refute has_element?(view, "[data-proposal=#{one}]")

    open(view, two)

    assert view |> form("#reject-#{two}", reject: %{reason: ""}) |> render_submit() =~
             "Escribe el motivo"

    view |> form("#reject-#{two}", reject: %{reason: "Out of date."}) |> render_submit()
    refute has_element?(view, "[data-proposal]")

    {:ok, view, _html} = live(owner, "/n/estudio/decide")
    assert has_element?(view, "#net-section .cj-count", "1")
  end

  test "AC1 a decision made on the screen is marked as a person's, with no key", %{
    owner: owner,
    one: one
  } do
    {:ok, view, _} = live(owner, "/n/estudio/decide")
    view |> open(one) |> element(~s(#approve-#{one})) |> render_click()

    d = WebHelpers.deps("estudio")

    [published] =
      d.events.read(d.scope, %{types: ["ClaimPublished"]})
      |> Enum.filter(&String.contains?(&1.stream, one))

    assert published.data[:human] == true
    refute Map.has_key?(published.data, :via)
  end

  test "DQ4 the new claims that nothing depends on can be approved together", %{
    owner: owner,
    one: one,
    two: two,
    dispute: dispute
  } do
    {:ok, view, _} = live(owner, "/n/estudio/decide")
    refute has_element?(view, "#selection")
    refute has_element?(view, "#select-#{dispute}")

    view |> element("#select-#{one}") |> render_click()
    view |> element("#select-#{two}") |> render_click()
    assert has_element?(view, "#selection", "2 propuestas seleccionadas")

    view |> element("#approve-selected") |> render_click()
    refute has_element?(view, "[data-proposal]")
    assert render(view) =~ "Hecho."
    refute has_element?(view, "#selection")
  end

  test "WB9 a dispute is settled by keeping the claim or by archiving it", %{
    owner: owner,
    dispute: dispute,
    live: live
  } do
    {:ok, view, _} = live(owner, "/n/estudio/decide")
    view |> open(dispute) |> element(~s(#keep-#{dispute})) |> render_click()
    refute has_element?(view, "[data-dispute]")

    {:ok, view, _} = live(owner, "/n/estudio/claims/#{live}")
    assert render(view) =~ "activa"
  end

  defp as_marta(id, action) do
    cmd = %{
      request_id: "dec-#{System.unique_integer([:positive])}-aaaa",
      ids: [id],
      action: action,
      reason: "Looked at."
    }

    {:ok, %{results: [%{ok: true}]}} = Decide.run(WebHelpers.deps("estudio"), "marta", cmd)
  end

  test "DI9 the answers to a dispute of an archived claim say that it stays archived", %{
    owner: owner,
    dispute: dispute,
    live: live
  } do
    as_marta(live, :archive)

    for {locale, keep, uphold, hint} <- [
          {"en", "Dismiss the dispute: it stays archived",
           "They are right: close, it stays archived", "Why they are right"},
          {"es", "Descartar la disputa: sigue archivada", "Tiene razón: cerrar, sigue archivada",
           "Por qué tiene razón"}
        ] do
      owner = Plug.Conn.put_req_header(owner, "accept-language", locale)
      {:ok, view, _} = live(owner, "/n/estudio/decide")
      open(view, dispute)

      assert has_element?(view, "#keep-#{dispute}", keep), render(view)
      assert has_element?(view, "#uphold-#{dispute} button", uphold)
      assert has_element?(view, ~s(#uphold-#{dispute} input[placeholder="#{hint}"]))
    end

    {:ok, view, _} = live(owner, "/n/estudio/decide")
    view |> open(dispute) |> element("#keep-#{dispute}") |> render_click()
    refute has_element?(view, "[data-dispute]")
  end

  test "WB9 DI7 a duplicate is kept here, and upheld by merging from the agent", %{owner: owner} do
    {_copy, _other, duplicate} = duplicate()

    for {locale, text} <- [
          {"en", "If they are right, merge the claims from your agent, with decide."},
          {"es", "Si tiene razón, fusiona las fichas desde tu agente, con decide."}
        ] do
      owner = Plug.Conn.put_req_header(owner, "accept-language", locale)
      {:ok, view, _} = live(owner, "/n/estudio/decide")
      open(view, duplicate)

      refute has_element?(view, "#uphold-#{duplicate}")
      assert has_element?(view, "#merge-#{duplicate}", text)
    end

    {:ok, view, _} = live(owner, "/n/estudio/decide")
    view |> open(duplicate) |> element("#keep-#{duplicate}") |> render_click()
    refute has_element?(view, ~s([data-dispute="#{duplicate}"]))
  end

  test "DI9 a duplicate of an archived claim is only dismissed: there is nothing left to merge",
       %{
         owner: owner
       } do
    {copy, _other, duplicate} = duplicate()
    as_marta(copy, :archive)

    {:ok, view, _} = live(owner, "/n/estudio/decide")
    open(view, duplicate)
    refute has_element?(view, "#uphold-#{duplicate}")
    refute has_element?(view, "#merge-#{duplicate}")

    view |> element("#keep-#{duplicate}") |> render_click()
    refute has_element?(view, ~s([data-dispute="#{duplicate}"]))
  end

  test "DI7 a duplicate whose other claim is archived says that there is nothing to merge", %{
    owner: owner
  } do
    {_copy, other, duplicate} = duplicate()
    as_marta(other, :archive)

    for {locale, text} <- [
          {"en", "The other claim is archived: there is nothing to merge."},
          {"es", "La otra ficha está archivada: no hay nada que fusionar."}
        ] do
      owner = Plug.Conn.put_req_header(owner, "accept-language", locale)
      {:ok, view, _} = live(owner, "/n/estudio/decide")
      open(view, duplicate)
      refute has_element?(view, "#uphold-#{duplicate}")
      refute has_element?(view, "#merge-#{duplicate}", "decide")
      assert has_element?(view, "#merge-#{duplicate}", text)
    end

    {:ok, view, _} = live(owner, "/n/estudio/decide")
    view |> open(duplicate) |> element("#keep-#{duplicate}") |> render_click()
    refute has_element?(view, ~s([data-dispute="#{duplicate}"]))
  end

  defp duplicate do
    [copy, other] =
      for text <- ["Cranes stop at 70 km/h.", "Cranes stop with wind over 70 km/h."],
          do: WebHelpers.propose("estudio", "marta", "projects", text).claim_id

    {:ok, %{dispute_id: duplicate}} =
      Dispute.run(WebHelpers.deps("estudio"), "ana", %{
        request_id: "disp-2-aaaa",
        id: copy,
        type: :duplicate,
        against: other,
        reason: "They say the same."
      })

    {copy, other, duplicate}
  end

  test "DI9 the history of a claim archived when its dispute was dismissed never says it stands",
       %{owner: owner, dispute: dispute, live: live} do
    as_marta(live, :archive)
    as_marta(dispute, :approve)

    for undone <- [false, true], {locale, neutral, stands} <- dismissals() do
      if undone and locale == "en", do: as_marta(live, :undo)
      owner = Plug.Conn.put_req_header(owner, "accept-language", locale)
      {:ok, view, _} = live(owner, "/n/estudio/claims/#{live}")

      assert has_element?(view, "#history", neutral), render(view)
      refute has_element?(view, "#history", stands)
    end
  end

  test "DI9 the history of a claim that stood keeps saying so, also if archived later", %{
    owner: owner,
    dispute: dispute,
    live: live
  } do
    as_marta(dispute, :approve)
    as_marta(live, :archive)

    for {locale, _neutral, stands} <- dismissals() do
      owner = Plug.Conn.put_req_header(owner, "accept-language", locale)
      {:ok, view, _} = live(owner, "/n/estudio/claims/#{live}")
      assert has_element?(view, "#history", stands), render(view)
    end
  end

  defp dismissals do
    [
      {"en", "Dispute dismissed", "Dispute dismissed: the claim stands"},
      {"es", "Disputa descartada", "Disputa descartada: se mantiene"}
    ]
  end

  test "WB9 a member who decides nowhere sees no buttons and the empty state", %{
    conn: conn,
    live: live
  } do
    weak_search("estudio", "ana", "Que lana usamos en la fachada?", live, "projects")

    {:ok, view, html} = live(conn, "/n/estudio/decide")
    assert html =~ "Nada pendiente"
    refute has_element?(view, "[data-proposal]")
    # WB19: no weak section for someone who decides nowhere
    refute has_element?(view, "[data-weak]")
  end

  test "WB19 a weak question appears with its claim and opens Aportar prefilled", %{
    owner: owner
  } do
    q = "Que lana usamos en la fachada ventilada?"
    claim = WebHelpers.propose("estudio", "marta", "projects", "The site closes at 18:00.")
    weak_search("estudio", "ana", q, claim.claim_id, "projects")

    {:ok, view, html} = live(owner, "/n/estudio/decide")

    assert html =~ "Preguntas que no encuentran su afirmación"
    assert has_element?(view, "[data-weak]", q)

    assert has_element?(
             view,
             "a[href=\"/n/estudio/claims/#{claim.claim_id}\"]",
             "The site closes at 18:00."
           )

    refute html =~ "found something, not an answer"
    assert has_element?(view, "#weak-form-0", "Añadir una formulación")

    href = "/n/estudio/contribute?" <> URI.encode_query(question: q, about: claim.claim_id)
    view |> element("#weak-form-0") |> render_click()
    assert_redirect(view, href)
  end

  test "WB19 dismissing a weak question hides it for the session", %{owner: owner} do
    q = "Que lana usamos en la fachada ventilada?"
    claim = WebHelpers.propose("estudio", "marta", "projects", "The site opens at 18:00.")
    weak_search("estudio", "ana", q, claim.claim_id, "projects")

    {:ok, view, _} = live(owner, "/n/estudio/decide")
    assert has_element?(view, "[data-weak]", q)

    view |> element("#weak-dismiss-0") |> render_click()
    refute has_element?(view, "[data-weak]")
  end

  test "WB9 the owner sees the gaps the use predicted and dismisses one", %{owner: owner} do
    d = WebHelpers.deps("estudio")
    q = "Which lift maintenance company do we use in Benimaclet?"

    {:ok, %{gap_id: gap_id}} =
      Tejente.Knowledge.Gaps.Application.ReportGap.run(d, "ana", %{
        request_id: "pred-1-aaaa",
        question: q,
        suggested_area: "rules"
      })

    # As `likely_gaps` leaves it after ADR-036/038: the use predicts it, no one asked yet.
    gap = d.gaps.get(d.scope, gap_id)

    :ok =
      d.gaps.save(Tejente.Knowledge.Shared.Domain.Tx.new(d.scope, []), %{
        gap
        | kind: :predicted,
          state: :predicted,
          requesters: [],
          count: 0
      })

    {:ok, view, html} = live(owner, "/n/estudio/decide")
    assert has_element?(view, "#net-section .cj-count", "4")
    assert has_element?(view, "[data-predicted]", q)

    view |> open(gap_id) |> element("#dismiss-predicted-#{gap_id}") |> render_click()
    refute has_element?(view, "[data-predicted]", q)

    send(view.pid, {:network_changed, "estudio"})
    assert has_element?(view, "#net-section .cj-count", "3")
  end

  test "WB19 a suspended network shows weak questions read-only", %{owner: owner} do
    q = "Que lana usamos en la fachada ventilada?"
    claim = WebHelpers.propose("estudio", "marta", "projects", "The site opens at 19:00.")
    weak_search("estudio", "ana", q, claim.claim_id, "projects")

    {:ok, _} =
      Tejente.Networks.Networks.Application.SuspendNetwork.run(%{
        actor: Tejente.Shared.Actor.system(),
        id: "estudio"
      })

    {:ok, view, html} = live(owner, "/n/estudio/decide")
    assert html =~ "La red está en solo lectura"
    refute has_element?(view, "#weak-form-0")
  end

  test "WB9 the screen and the counter follow what another owner decides", %{
    owner: owner,
    one: one
  } do
    {:ok, view, _} = live(owner, "/n/estudio/decide")

    {:ok, _} =
      Tejente.Knowledge.Claims.Application.Decide.run(WebHelpers.deps("estudio"), "marta", %{
        request_id: "ext-1-aaaa",
        ids: [one],
        action: :approve
      })

    send(view.pid, {:network_changed, "estudio"})
    html = render(view)
    assert has_element?(view, "#net-section .cj-count", "2")
    refute html =~ "8 cm of mineral wool"
  end

  test "WB9 a suspended network shows the inbox without decision buttons", %{
    owner: owner,
    one: one
  } do
    {:ok, _} =
      Tejente.Networks.Networks.Application.SuspendNetwork.run(%{
        actor: Tejente.Shared.Actor.system(),
        id: "estudio"
      })

    {:ok, view, _} = live(owner, "/n/estudio/decide")
    refute has_element?(view, "#select-#{one}")
    refute has_element?(open(view, one), "#approve-#{one}")
  end

  test "WB9 a proposal shows the phrasings it will answer to", %{owner: owner} do
    d = WebHelpers.deps("estudio")

    {:ok, %{claim_id: id}} =
      Tejente.Knowledge.Claims.Application.Propose.run(
        d,
        "ana",
        %{
          request_id: "imp-1-aaaa",
          type: :new,
          area: "rules",
          text: "Roofs in zone B use EPDM membranes.",
          source: %{location: "drive://seed", excerpt: "Roofs in zone B use EPDM membranes."}
        },
        %{
          import: %{
            job: "import_1",
            batch: 0,
            risk: 1,
            reconciliation: :new,
            questions: ["¿Qué membrana usan los tejados?"]
          }
        }
      )

    {:ok, view, _} = live(owner, "/n/estudio/decide")

    assert has_element?(
             open(view, id),
             "[data-questions=#{id}]",
             "¿Qué membrana usan los tejados?"
           )
  end

  # An ingest left two proposals in `rules` and suggested that the second one uses the first.
  defp linked_proposals do
    d = WebHelpers.deps("estudio")
    wool = "Facades in zone B are insulated with mineral wool, 8 cm thick."
    anchors = "The mineral wool of the facades is fixed with stainless steel anchors."

    [{wool_id, "0:0"}, {anchors_id, "0:1"}] =
      for {text, ref} <- [{wool, "0:0"}, {anchors, "0:1"}] do
        {:ok, %{claim_id: id}} =
          Tejente.Knowledge.Claims.Application.Propose.run(
            d,
            "ana",
            %{
              request_id: "imp-" <> ref,
              type: :new,
              area: "rules",
              text: text,
              source: %{location: "drive://linked", excerpt: text}
            },
            %{import: %{job: "import_9", ref: ref, batch: 0, risk: 1, reconciliation: :new}}
          )

        {id, ref}
      end

    job = %Tejente.Knowledge.Ingest.Domain.ImportJob{
      id: "import_9",
      area: "rules",
      actor: "ana",
      location: "drive://linked",
      status: :done,
      links: [
        %{
          from: "0:1",
          to: "0:0",
          type: :uses,
          confidence: 0.9,
          reason: "The anchors fix the wool."
        }
      ]
    }

    :ok = d.uow.in_area(d.scope, "rules", &d.imports.save(&1, job))
    %{wool: wool_id, anchors: anchors_id}
  end

  test "IN16 a proposal shows the links that leave it and drops one with a click", %{owner: owner} do
    %{wool: wool, anchors: anchors} = linked_proposals()
    {:ok, view, _} = live(owner, "/n/estudio/decide")
    refute has_element?(open(view, wool), "[data-links=#{wool}]")
    open(view, anchors)

    assert has_element?(view, "[data-links=#{anchors}]", "Enlaces:")
    assert has_element?(view, "[data-links=#{anchors}]", "usa")
    assert has_element?(view, "[data-links=#{anchors}]", "mineral wool, 8 cm thick")
    refute has_element?(view, "[data-links=#{anchors}]", "heredaría duda")

    view |> element("#drop-link-#{anchors}-#{wool}") |> render_click()

    refute has_element?(view, "[data-links]")
    assert has_element?(view, "[data-proposal=#{anchors}]")
    assert render(view) =~ "Enlace quitado"
  end

  test "IN16 a link to a claim in doubt says it would inherit the doubt", %{owner: owner} do
    %{wool: wool, anchors: anchors} = linked_proposals()
    d = WebHelpers.deps("estudio")

    {:ok, view, _} = live(owner, "/n/estudio/decide")
    view |> open(wool) |> element(~s(#approve-#{wool})) |> render_click()

    doubtful =
      Tejente.Knowledge.Claims.Domain.Claim.add_suspicion(
        d.claims.get(d.scope, wool),
        Tejente.Knowledge.Shared.Domain.SuspicionCause.new(wool, :source_changed)
      )

    :ok = d.uow.in_area(d.scope, "rules", &d.claims.save(&1, doubtful))
    send(view.pid, {:network_changed, "estudio"})

    assert has_element?(open(view, anchors), "[data-links=#{anchors}]", "heredaría duda")
  end

  test "IN16 approving several together keeps their links", %{owner: owner} do
    %{wool: wool, anchors: anchors} = linked_proposals()
    {:ok, view, _} = live(owner, "/n/estudio/decide")

    view |> element("#select-#{wool}") |> render_click()
    view |> element("#select-#{anchors}") |> render_click()
    view |> element("#approve-selected") |> render_click()

    refute has_element?(view, "[data-proposal=#{anchors}]")
    d = WebHelpers.deps("estudio")
    assert d.graph.exists?(d.scope, %{from: anchors, to: wool, type: :uses})
  end

  describe "the list (DQ1–DQ3)" do
    test "DQ1 the tiles count each type and filter the list", %{owner: owner} do
      {:ok, view, _} = live(owner, "/n/estudio/decide")

      assert has_element?(view, "#tile-all", "3")
      assert has_element?(view, "#tile-propuestas", "2")
      assert has_element?(view, "#tile-disputas", "1")
      assert has_element?(view, "#tile-sin-respuesta", "0")
      assert has_element?(view, "#tile-caducan", "0")

      view |> element("#tile-disputas") |> render_click()
      assert_patch(view, "/n/estudio/decide?tipo=disputas")
      assert has_element?(view, "[data-dispute]")
      refute has_element?(view, "[data-proposal]")
      assert has_element?(view, "#pending-count", "1 asunto")
      assert has_element?(view, "#tile-propuestas", "2")
    end

    test "DQ2 keywords and filters are chips that can be removed", %{owner: owner} do
      {:ok, view, _} = live(owner, "/n/estudio/decide?q=roofs&quien=persona")

      assert has_element?(view, "#pending-count", "1 asunto")
      assert has_element?(view, "[data-proposal]", "Roofs in zone B")
      assert has_element?(view, "#pending-count a[aria-label='Quitar el filtro «roofs»']")
      assert has_element?(view, "#pending-count a[aria-label='Quitar el filtro Una persona']")

      view |> element("#pending-count a", "Quitar filtros") |> render_click()
      assert_patch(view, "/n/estudio/decide")
      assert has_element?(view, "#pending-count", "3 asuntos")

      view |> form("#pending-filters", f: %{quien: "agente"}) |> render_change()
      assert_patch(view, "/n/estudio/decide?quien=agente")
      assert render(view) =~ "Nada coincide con los filtros"
    end

    test "DQ1 pages of 20 with «Ver 20 más»", %{owner: owner} do
      for i <- 1..19, do: WebHelpers.propose("estudio", "ana", "rules", "Site rule number #{i}.")

      {:ok, view, _} = live(owner, "/n/estudio/decide")
      assert render(view) =~ "Mostrando 20 de 22"

      view |> element("#pending-more") |> render_click()
      assert render(view) =~ "Mostrando 22 de 22"
      refute has_element?(view, "#pending-more")
    end

    test "DQ3 an expiring claim is renewed, or archived with a reason", %{
      owner: owner,
      live: live
    } do
      %{claim_id: a} = WebHelpers.propose("estudio", "marta", "projects", "Crane permit A.")
      %{claim_id: b} = WebHelpers.propose("estudio", "marta", "projects", "Crane permit B.")
      d = WebHelpers.deps("estudio")

      for id <- [a, b] do
        claim = d.claims.get(d.scope, id)
        soon = DateTime.add(DateTime.utc_now(), 3 * 86_400, :second)

        :ok =
          d.uow.in_area(d.scope, "projects", &d.claims.save(&1, %{claim | valid_until: soon}))
      end

      {:ok, view, _} = live(owner, "/n/estudio/decide?tipo=caducan")
      assert has_element?(view, "#tile-caducan", "2")
      refute has_element?(view, "[data-expiry=#{live}]")

      view |> open(a) |> element("#renew-#{a}") |> render_click()
      refute has_element?(view, "[data-expiry=#{a}]")

      open(view, b)

      assert view |> form("#archive-#{b}", archive: %{reason: " "}) |> render_submit() =~
               "Escribe el motivo"

      view |> form("#archive-#{b}", archive: %{reason: "No crane."}) |> render_submit()
      refute has_element?(view, "[data-expiry]")
      assert d.claims.get(d.scope, b).state == :archived
    end

    test "DQ3 a gap is answered in Aportar and closed without a reason", %{owner: owner} do
      d = WebHelpers.deps("estudio")

      {:ok, %{gap_id: gap}} =
        Tejente.Knowledge.Gaps.Application.ReportGap.run(d, "ana", %{
          request_id: "gap-1-aaaa",
          question: "Who signs the handover?",
          suggested_area: "rules"
        })

      {:ok, view, _} = live(owner, "/n/estudio/decide")
      open(view, gap)

      href = "/n/estudio/contribute?" <> URI.encode_query(question: "Who signs the handover?")
      assert has_element?(view, ~s(a[href="#{href}"]), "Responder")

      view |> element("#close-#{gap}") |> render_click()
      refute has_element?(view, "[data-gap]")
    end

    test "DQ3 a row says who brought it, and through which agent", %{owner: owner} do
      d = WebHelpers.deps("estudio")
      caller = %{actor: "ana", api_key_id: "key_1", api_key_name: "Claude laptop"}
      d = %{d | scope: %{d.scope | caller: caller}}

      {:ok, %{claim_id: id}} =
        Tejente.Knowledge.Claims.Application.Propose.run(d, "ana", %{
          request_id: "agent-1-aaaa",
          type: :new,
          area: "rules",
          text: "Scaffolds are inspected weekly.",
          source: %{location: "drive://seed", excerpt: "Scaffolds are inspected weekly."}
        })

      {:ok, view, _} = live(owner, "/n/estudio/decide?quien=agente")
      assert has_element?(view, "#row-#{id}", "Agente «Claude laptop» · por ana")
    end
  end
end
