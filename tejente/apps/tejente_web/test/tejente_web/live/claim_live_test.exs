defmodule TejenteWeb.ClaimLiveTest do
  # WB8: the page of one claim (mock-ups Ficha and FichaMovil).
  use TejenteWeb.Test.ConnCase, async: false

  alias TejenteWeb.Test.{AuthHelpers, McpHelpers, WebHelpers}

  @wool "Ventilated facade insulation uses 8 cm mineral wool in zone B."
  @norm "CTE DB-HE: maximum transmittance in zone B is 0.41."

  defp event_count(network) do
    d = WebHelpers.deps(network)
    d.scope |> d.events.read(%{}) |> Enum.count()
  end

  # ana is a member without roles; "partner" members own every area
  setup %{conn: conn} do
    ctx = WebHelpers.network_with_members(conn, "estudio")
    %{claim_id: wool} = WebHelpers.propose("estudio", "marta", "projects", @wool)
    %{claim_id: norm} = WebHelpers.propose("estudio", "marta", "projects", @norm)

    {:ok, _} =
      Tejente.Knowledge.Graph.Application.Link.run(WebHelpers.deps("estudio"), "marta", %{
        request_id: "link-1-aaaa",
        from: wool,
        to: norm,
        type: :depends_on
      })

    Map.merge(ctx, %{wool: wool, norm: norm})
  end

  test "WB8 shows the claim with its strip, its history and what depends on it", %{
    conn: conn,
    wool: wool,
    norm: norm
  } do
    {:ok, _view, html} = live(conn, "/n/estudio/claims/#{norm}")
    assert html =~ @norm
    assert html =~ "activa"
    assert html =~ "Historial"
    assert html =~ "Publicada"
    refute html =~ "published (active)"
    assert html =~ "Dependen de ella · 1"
    assert html =~ @wool

    {:ok, view, html} = live(conn, "/n/estudio/claims/#{wool}")
    refute html =~ "Dependen de ella"
    assert has_element?(view, "#relies-on", @norm)
    refute has_element?(view, "#on-map")
  end

  test "WB8 opens the original text that was stored with the claim", %{conn: conn, wool: wool} do
    {:ok, view, _} = live(conn, "/n/estudio/claims/#{wool}")
    view |> element("#open-source") |> render_click()
    assert render(view) =~ "drive://seed"
  end

  test "WB8 a claim that does not exist, or that the member cannot see, goes back to Explorar",
       %{conn: conn} do
    %{claim_id: hidden} =
      WebHelpers.propose("estudio", "marta", "projects", "Secret partner pay.", %{
        visibility: "role:partner"
      })

    assert {:error,
            {:live_redirect,
             %{to: "/n/estudio/explore", flash: %{"error" => "No encuentras esa ficha."}}}} =
             live(conn, "/n/estudio/claims/#{hidden}")

    assert {:error, {:live_redirect, %{to: "/n/estudio/explore"}}} =
             live(conn, "/n/estudio/claims/claim_nope")
  end

  test "WB8 disputing needs a reason, then the claim shows as disputed", %{conn: conn, wool: wool} do
    {:ok, view, _} = live(conn, "/n/estudio/claims/#{wool}")
    refute has_element?(view, "#dispute-form")

    assert view |> element("#toggle-dispute") |> render_click() =~ "se escala en 14 días"

    assert view |> form("#dispute-form", dispute: %{reason: "  "}) |> render_submit() =~
             "Escribe el motivo"

    html =
      view
      |> form("#dispute-form", dispute: %{reason: "The wool thickness changed in 2027."})
      |> render_submit()

    assert html =~ "en disputa"
    assert html =~ "Disputa registrada"
  end

  test "WB8 following a claim can be undone", %{conn: conn, wool: wool} do
    {:ok, view, _} = live(conn, "/n/estudio/claims/#{wool}")
    assert view |> element("#follow") |> render_click() =~ "Siguiendo ✓"

    # remembered when coming back
    {:ok, view, html} = live(conn, "/n/estudio/claims/#{wool}")
    assert html =~ "Siguiendo ✓"
    refute view |> element("#unfollow") |> render_click() =~ "Siguiendo ✓"
    assert has_element?(view, "#follow")
  end

  test "WB8 only the owner of the area sees renew and archive, and archiving needs a reason", %{
    conn: conn,
    wool: wool
  } do
    {:ok, view, _} = live(conn, "/n/estudio/claims/#{wool}")
    refute has_element?(view, "#renew")
    refute has_element?(view, "#archive-form")

    owner = WebHelpers.owner_conn("estudio", "marta")
    {:ok, view, _} = live(owner, "/n/estudio/claims/#{wool}")
    assert has_element?(view, "#renew")

    assert view |> form("#archive-form", archive: %{reason: ""}) |> render_submit() =~
             "Escribe el motivo"

    view |> form("#archive-form", archive: %{reason: "No longer used."}) |> render_submit()
    assert render(view) =~ "archivada"
  end

  test "WB13 the owner can preview what archiving would do, and nothing changes", %{
    conn: conn,
    norm: norm,
    wool: wool
  } do
    {:ok, view, _} = live(conn, "/n/estudio/claims/#{norm}")
    refute has_element?(view, "#simulate")

    owner = WebHelpers.owner_conn("estudio", "marta")
    {:ok, view, _} = live(owner, "/n/estudio/claims/#{norm}")
    events = event_count("estudio")
    view |> element("#simulate") |> render_click()
    assert has_element?(view, "#simulation", "1 fichas quedarían sospechosas en 1 áreas")

    assert has_element?(
             view,
             "#simulation",
             "Puede haber otras fichas afectadas que no puedes ver."
           )

    # both claims are still active, and nothing was emitted
    for id <- [norm, wool] do
      assert WebHelpers.deps("estudio").claims.get(WebHelpers.deps("estudio").scope, id).state ==
               :active
    end

    assert event_count("estudio") == events
    assert render(view) =~ "activa"
    refute render(view) =~ "archivada"
  end

  test "WB13 the preview says nothing of what the owner cannot see, in en and es", %{conn: conn} do
    areas = [
      %{"id" => "projects", "owner" => "role:partner", "policy" => %{"level" => "open"}},
      %{
        "id" => "vault",
        "owner" => "role:director",
        "policy" => %{"level" => "open", "defaultVisibility" => "role:director"}
      }
    ]

    network = McpHelpers.create_network("reserva", areas)
    marta = AuthHelpers.create_user()
    McpHelpers.add_member(network, marta, "marta", ["role:partner"])
    dora = AuthHelpers.create_user()
    McpHelpers.add_member(network, dora, "dora", ["role:director"])

    %{claim_id: base} = WebHelpers.propose(network, "marta", "projects", @norm)
    %{claim_id: seen} = WebHelpers.propose(network, "marta", "projects", @wool)

    %{claim_id: hidden} =
      WebHelpers.propose(network, "dora", "vault", "The vault follows the zone B limit.")

    for {from, actor} <- [{seen, "marta"}, {hidden, "dora"}] do
      {:ok, _} =
        Tejente.Knowledge.Graph.Application.Link.run(WebHelpers.deps(network), actor, %{
          request_id: "link-" <> from,
          from: from,
          to: base,
          type: :depends_on
        })
    end

    owner = Phoenix.ConnTest.init_test_session(conn, %{"user_token" => marta.token})

    for {locale, figures, notice} <- [
          {"en", "1 claims would become suspect in 1 areas",
           "There may be other claims affected that you cannot see."},
          {"es", "1 fichas quedarían sospechosas en 1 áreas",
           "Puede haber otras fichas afectadas que no puedes ver."}
        ] do
      owner = Plug.Conn.put_req_header(owner, "accept-language", locale)
      {:ok, view, _} = live(owner, "/n/#{network}/claims/#{base}")
      view |> element("#simulate") |> render_click()

      assert has_element?(view, "#simulation", figures)
      assert has_element?(view, "#simulation", notice)
      text = view |> element("#simulation") |> render()
      refute text =~ "more that you cannot see"
      refute text =~ "que no ves"
      refute text =~ "vault"
    end
  end

  test "WB13 a suspended network offers no preview, as it offers no decision", %{norm: norm} do
    {:ok, _} =
      Tejente.Networks.Networks.Application.SuspendNetwork.run(%{
        actor: Tejente.Shared.Actor.system(),
        id: "estudio"
      })

    owner = WebHelpers.owner_conn("estudio", "marta")
    {:ok, view, _} = live(owner, "/n/estudio/claims/#{norm}")
    refute has_element?(view, "#simulate")
  end

  test "WB13 a claim that cannot be archived says why instead of giving figures", %{norm: norm} do
    owner = WebHelpers.owner_conn("estudio", "marta")
    {:ok, view, _} = live(owner, "/n/estudio/claims/#{norm}")
    view |> form("#archive-form", archive: %{reason: "Old."}) |> render_submit()

    view |> element("#simulate") |> render_click()
    refute has_element?(view, "#simulation")
  end

  test "WB8 the page refreshes when somebody else changes the claim", %{conn: conn, wool: wool} do
    {:ok, view, _} = live(conn, "/n/estudio/claims/#{wool}")

    {:ok, _} =
      Tejente.Knowledge.Claims.Application.Decide.run(WebHelpers.deps("estudio"), "marta", %{
        request_id: "d-arch-1",
        ids: [wool],
        action: :archive,
        reason: "Replaced."
      })

    send(view.pid, {:network_changed, "estudio"})
    assert render(view) =~ "archivada"
  end

  test "VF1 a proposed change is announced, and only who decides it can go and do it", %{
    conn: conn,
    wool: wool
  } do
    WebHelpers.propose("estudio", "ana", "rules", "unrelated")

    {:ok, _} =
      Tejente.Knowledge.Claims.Application.Propose.run(
        WebHelpers.deps("estudio"),
        "ana",
        %{
          request_id: "chg-1-aaaa",
          type: :change,
          about: wool,
          area: "projects",
          text: "Ventilated facades use 12 cm of wool.",
          source: %{location: "drive://v2", excerpt: "12 cm"}
        },
        %{force_review: true}
      )

    {:ok, view, _} = live(conn, "/n/estudio/claims/#{wool}")
    assert has_element?(view, "#pending", "Ventilated facades use 12 cm of wool.")
    refute has_element?(view, "#pending a")

    owner = WebHelpers.owner_conn("estudio", "marta")
    {:ok, view, _} = live(owner, "/n/estudio/claims/#{wool}")
    assert has_element?(view, ~s(#pending a[href^="/n/estudio/decide?q="]), "Decidir")
  end

  test "VF1 the history shows my own questions and never those of others", %{
    conn: conn,
    wool: wool
  } do
    d = WebHelpers.deps("estudio")

    for {actor, question} <- [
          {"ana", "mineral wool facade ana?"},
          {"marta", "secret wool marta?"}
        ] do
      :ok =
        d.usage.record(d.scope, %{
          at: DateTime.utc_now(),
          actor: actor,
          question: question,
          answered: true,
          result_ids: [wool]
        })
    end

    {:ok, view, html} = live(conn, "/n/estudio/claims/#{wool}")
    assert html =~ "Ha respondido 2 preguntas este año"
    assert has_element?(view, "#history", "mineral wool facade ana?")
    refute html =~ "secret wool marta?"
  end

  test "VF1 a long list of dependents is cut and opens on demand", %{conn: conn, norm: norm} do
    d = WebHelpers.deps("estudio")

    for i <- 1..6 do
      %{claim_id: id} =
        WebHelpers.propose("estudio", "marta", "projects", "Dependent rule number #{i}.")

      {:ok, _} =
        Tejente.Knowledge.Graph.Application.Link.run(d, "marta", %{
          request_id: "dep-#{i}-aaaa",
          from: id,
          to: norm,
          type: :depends_on
        })
    end

    {:ok, view, html} = live(conn, "/n/estudio/claims/#{norm}")
    assert html =~ "Dependen de ella · 7"
    assert has_element?(view, "#more-down", "2 más")
    view |> element("#more-down") |> render_click()
    refute has_element?(view, "#more-down")
  end

  test "WB8 shows the phrasings the claim answers to, once indexed", %{conn: conn} do
    d = WebHelpers.deps("estudio")

    {:ok, %{claim_id: id}} =
      Tejente.Knowledge.Claims.Application.Propose.run(
        d,
        "marta",
        %{
          request_id: "alias-1-aaaa",
          type: :new,
          area: "projects",
          text: "Roofs in zone B use EPDM membranes.",
          source: %{location: "drive://alias", excerpt: "Roofs in zone B use EPDM membranes."}
        },
        %{
          import: %{
            job: "import_a",
            batch: 0,
            risk: 1,
            reconciliation: :new,
            questions: ["Which membranes cover the roofs in zone B?"]
          }
        }
      )

    {:ok, %{indexed: 1}} = Tejente.Knowledge.Search.Application.IndexAliases.run(d, id)

    {:ok, view, html} = live(conn, "/n/estudio/claims/#{id}")
    assert has_element?(view, "#aliases")
    assert html =~ "Cómo se encuentra esta ficha"
    assert html =~ "Which membranes cover the roofs in zone B?"
  end

  test "WB8 says when the sweep has not processed a claim yet", %{conn: conn, wool: wool} do
    {:ok, view, html} = live(conn, "/n/estudio/claims/#{wool}")
    assert has_element?(view, "#aliases")
    assert html =~ "aún no la ha procesado"
  end

  defp decide!(network, actor, cmd) do
    cmd = Map.put(cmd, :request_id, McpHelpers.unique("d"))

    {:ok, %{results: [%{ok: true}]}} =
      Tejente.Knowledge.Claims.Application.Decide.run(WebHelpers.deps(network), actor, cmd)
  end

  defp state_of(network, id),
    do: WebHelpers.deps(network).claims.get(WebHelpers.deps(network).scope, id).state

  test "WB24 who may undo sees the button, who decided and until when, in en and es", %{
    conn: conn,
    norm: norm
  } do
    owner = WebHelpers.owner_conn("estudio", "marta")
    {:ok, view, _} = live(owner, "/n/estudio/claims/#{norm}")
    refute has_element?(view, "#undo-form")

    view |> form("#archive-form", archive: %{reason: "Wrong one."}) |> render_submit()
    assert has_element?(view, "#undo-form", "la archivó el")

    # a member who owns nothing sees the claim and no button
    {:ok, other, _} = live(conn, "/n/estudio/claims/#{norm}")
    refute has_element?(other, "#undo-form")

    for {locale, who, button, history} <- [
          {"en", "marta archived it on", "Undo", "Archive undone"},
          {"es", "marta la archivó el", "Deshacer", "Archivado deshecho"}
        ] do
      owner = Plug.Conn.put_req_header(owner, "accept-language", locale)
      {:ok, view, _} = live(owner, "/n/estudio/claims/#{norm}")
      assert has_element?(view, "#undo-form", who), render(view)
      assert has_element?(view, "#undo-form button", button)
      refute has_element?(view, "#history", history)
    end

    {:ok, view, _} = live(owner, "/n/estudio/claims/#{norm}")

    assert view |> form("#undo-form", undo: %{reason: " "}) |> render_submit() =~
             "Escribe el motivo"

    assert state_of("estudio", norm) == :archived

    html = view |> form("#undo-form", undo: %{reason: "It was the other."}) |> render_submit()
    assert html =~ "Decisión deshecha."
    assert html =~ "Archivado deshecho: It was the other."
    refute has_element?(view, "#undo-form")
    assert state_of("estudio", norm) == :active

    for {locale, line} <- [{"en", "Archive undone: It was the other."}] do
      owner = Plug.Conn.put_req_header(owner, "accept-language", locale)
      {:ok, view, _} = live(owner, "/n/estudio/claims/#{norm}")
      assert has_element?(view, "#history", line)
    end
  end

  test "WB24 a rejected proposal offers the undo on its page", %{conn: conn} do
    areas = [
      %{"id" => "projects", "owner" => "role:partner", "policy" => %{"level" => "reviewed"}}
    ]

    network = McpHelpers.create_network("retract", areas)
    marta = AuthHelpers.create_user()
    McpHelpers.add_member(network, marta, "marta", ["role:partner"])
    %{claim_id: id} = WebHelpers.propose(network, "marta", "projects", @wool)
    decide!(network, "marta", %{ids: [id], action: :reject, reason: "Not yet."})

    owner = Phoenix.ConnTest.init_test_session(conn, %{"user_token" => marta.token})
    {:ok, view, _} = live(owner, "/n/#{network}/claims/#{id}")
    assert has_element?(view, "#undo-form", "marta la rechazó el")

    html = view |> form("#undo-form", undo: %{reason: "It was right."}) |> render_submit()
    assert html =~ "Rechazo deshecho: It was right."
    assert state_of(network, id) == :proposed
  end

  test "WB24 a suspended network offers no undo, and a refusal is said in words", %{norm: norm} do
    owner = WebHelpers.owner_conn("estudio", "marta")
    decide!("estudio", "marta", %{ids: [norm], action: :archive, reason: "Old."})
    {:ok, view, _} = live(owner, "/n/estudio/claims/#{norm}")

    # somebody else undid it while the page was open
    decide!("estudio", "marta", %{ids: [norm], action: :undo, reason: "Back."})
    html = render_submit(view, "undo", %{"undo" => %{"reason" => "Back."}})
    assert html =~ "No hay nada que deshacer: la ficha ha cambiado entretanto."

    decide!("estudio", "marta", %{ids: [norm], action: :archive, reason: "Old."})

    {:ok, _} =
      Tejente.Networks.Networks.Application.SuspendNetwork.run(%{
        actor: Tejente.Shared.Actor.system(),
        id: "estudio"
      })

    {:ok, view, _} = live(owner, "/n/estudio/claims/#{norm}")
    refute has_element?(view, "#undo-form")
  end
end
