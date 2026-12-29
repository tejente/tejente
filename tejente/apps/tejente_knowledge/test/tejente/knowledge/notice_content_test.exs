defmodule Tejente.Knowledge.NoticeContentTest do
  # XN6-XN8 (SPRINT-149, ADR-142): what a notice carries, what it does not and how big it may be.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.NoticesWorld
  import Tejente.Knowledge.Test.NoticeItems

  alias Tejente.Knowledge.Cases.Domain.Case
  alias Tejente.Knowledge.ExternalSystems.Application.Notice
  alias Tejente.Knowledge.ExternalSystems.Domain.Endpoint
  alias Tejente.Knowledge.Test.Fixture

  @doc_path Path.expand("../../../../../../docs/EXTERNAL_SYSTEMS.md", __DIR__)

  setup do
    w = Fixture.setup()
    system!(w, "extsys_a")

    workflow!(w, %{
      notifies: [asks("extsys_a", ["case.started", "case.advanced", "case.blocked"])]
    })

    %{work_id: analyse, case_id: case_id} = start!(w, "Acme extension")
    Map.merge(w, %{case_id: case_id, analyse: analyse})
  end

  defp deliveries(w), do: w.d.scope |> w.d.deliveries.recent("extsys_a", 100) |> Enum.reverse()

  # the body of the `n`th notice, composed now for a system allowed `areas`
  defp body(w, n \\ 0, areas \\ ["projects"]) do
    {:ok, body} = Notice.compose(w.d, Enum.at(deliveries(w), n), %Endpoint{areas: areas})
    body
  end

  defp notice(w, n), do: w |> body(n) |> JSON.decode!()

  defp case_of(w, n \\ 0), do: notice(w, n)["case"]

  # a plan with a client on its work, notes, a result and one of everything hanging
  defp filled(w) do
    entity!(w, "ent_client", "projects", "Acme S.L.",
      aliases: ["Acme"],
      external_id: "CLI-0042"
    )

    link!(w, "ent_client", w.analyse)
    note!(w, w.analyse, 1, "The client wants it before summer.")
    plan = close!(w, w.analyse, "Scope agreed.")
    claim!(w, "claim_fee", "projects", "The fee of an extension is 8 percent.")
    gap!(w, "gap_permit", "projects", "Which permit does the extension need?")
    entity!(w, "ent_drive", "projects", "Shared drive")
    pointer!(w, "pointer_plans", "projects", "Plans of the house", "ent_drive")
    document!(w, "doc_offer", "projects", "Signed offer")
    work!(w, "work_survey", "projects", "Survey the house", description: "Measure every room.")

    attach!(w, w.case_id, [
      {:claim, "claim_fee"},
      {:gap, "gap_permit"},
      {:pointer, "pointer_plans"},
      {:document, "doc_offer"},
      {:work, "work_survey"}
    ])

    Map.put(w, :plan, plan)
  end

  test "XN6 carries the event, the network and the case with each phase and its work", w do
    w = filled(w)
    notice = notice(w, 1)
    [_, advanced] = deliveries(w)

    assert %{
             "version" => 1,
             "type" => "notice",
             "id" => id,
             "sequence" => 2,
             "truncated" => false,
             "network" => %{"id" => "acme", "name" => "Acme Studio"}
           } = notice

    assert id == advanced.id

    assert %{
             "name" => "case.advanced",
             "time" => "2026-12-10T10:00:00" <> _,
             "by" => "Pedro Gil",
             "phase" => "planificacion"
           } = notice["event"]

    c = notice["case"]
    assert %{"name" => "Acme extension", "state" => "open", "phase" => "planificacion"} = c
    assert c["workflow"] == %{"name" => "Delivery", "version" => 1}
    assert c["link"] == "https://tejente.example.com/n/acme/cases/" <> w.case_id
    assert [%{"kind" => "started", "by" => "Marta Ruiz"} | _] = c["history"]

    assert [first, %{"phase" => "planificacion", "work" => planning}] = c["phases"]

    assert %{
             "phase" => "analisis",
             "outcome" => "done",
             "closed_by" => "Pedro Gil",
             "work" => %{
               "title" => "Analyse Acme extension",
               "description" => "What analisis asks of Acme extension.",
               "acceptance" => "Done when analisis is.",
               "state" => "done",
               "assignees" => ["Pedro Gil"],
               "result" => %{"outcome" => "done", "reason" => "Scope agreed."},
               "notes" => [%{"by" => "Pedro Gil", "text" => "The client wants it before summer."}]
             }
           } = first

    assert planning["state"] == "open"
  end

  test "XN6 carries the entities of its works and what hangs from it, with its text", w do
    c = case_of(filled(w), 1)

    assert [
             %{
               "id" => "ent_client",
               "type" => "client",
               "name" => "Acme S.L.",
               "aliases" => ["Acme"],
               "external_id" => "CLI-0042"
             }
           ] = c["entities"]

    assert [%{"text" => "The fee of an extension is 8 percent.", "state" => "active"}] =
             c["claims"]

    assert [%{"question" => "Which permit does the extension need?"}] = c["gaps"]

    assert [%{"name" => "Plans of the house", "description" => "Where Plans of the house lives."}] =
             c["pointers"]

    assert [%{"title" => "Survey the house", "description" => "Measure every room."}] = c["works"]
    assert c["documents"] == [%{"id" => "doc_offer", "title" => "Signed offer"}]
  end

  test "XN6 a system of the case carries no address and no trust it had stored", w do
    entity!(w, "ent_crm", "projects", "CRM",
      kind: :system,
      webhook_url: "https://crm.example.com/secret-path",
      trusted: true
    )

    attach!(w, w.case_id, [{:entity, "ent_crm"}])
    link!(w, "ent_crm", w.analyse)

    assert [entity] = case_of(w)["entities"]
    assert Map.keys(entity) |> Enum.sort() == ~w(aliases id name type)
    refute body(w) =~ "secret-path"
  end

  test "XN6 a client that hangs from the case itself goes too", w do
    entity!(w, "ent_client", "projects", "Acme S.L.")
    attach!(w, w.case_id, [{:entity, "ent_client"}])
    assert [%{"name" => "Acme S.L."}] = case_of(w)["entities"]
  end

  test "XN6 matches the example of the page for whoever receives the notices", w do
    w = filled(w)

    [_, example] =
      Regex.run(~r/<!-- notice-example -->\s*```json\n(.*?)\n```/s, File.read!(@doc_path))

    assert JSON.decode!(example) == notice(w, 1)
  end

  test "XN7 what a system is not allowed changes no byte, and nothing counts it", w do
    w = filled(w)
    before = body(w, 1)

    # one of everything of an area the system is not allowed, on the case and on its works
    entity!(w, "ent_x", "regulations", "HIDDEN entity")
    link!(w, "ent_x", w.plan)
    claim!(w, "claim_x", "regulations", "HIDDEN claim")
    gap!(w, "gap_x", "regulations", "HIDDEN gap")
    gap!(w, "gap_none", nil, "HIDDEN gap of no area")
    pointer!(w, "pointer_x", "regulations", "HIDDEN pointer", "ent_drive")
    pointer!(w, "pointer_far", "projects", "HIDDEN destination", "ent_x")
    pointer!(w, "pointer_new", "projects", "HIDDEN proposed", "ent_drive", state: :proposed)
    work!(w, "work_x", "regulations", "HIDDEN work")
    document!(w, "doc_x", "regulations", "HIDDEN document")
    document!(w, "doc_shared", "projects", "HIDDEN shared", restricted: true)

    document!(w, "doc_named", "projects", "HIDDEN named",
      restricted: true,
      share_with: [%{to: "marta", until: nil, outside?: false}]
    )

    document!(w, "doc_old", "projects", "HIDDEN retired", status: :retired)
    claim!(w, "claim_role", "projects", "HIDDEN restricted", visibility: "role:partner")
    entity!(w, "ent_gone", "regulations", "HIDDEN survivor")
    entity!(w, "ent_merged", "projects", "HIDDEN merged", merged_into: "ent_gone")

    attach!(w, w.case_id, [
      {:entity, "ent_x"},
      {:entity, "ent_merged"},
      {:claim, "claim_x"},
      {:claim, "claim_role"},
      {:claim, "claim_missing"},
      {:gap, "gap_x"},
      {:gap, "gap_none"},
      {:pointer, "pointer_x"},
      {:pointer, "pointer_far"},
      {:pointer, "pointer_new"},
      {:work, "work_x"},
      {:document, "doc_x"},
      {:document, "doc_shared"},
      {:document, "doc_named"},
      {:document, "doc_old"}
    ])

    assert body(w, 1) == before
    refute before =~ "HIDDEN"
    # with every area allowed the same things are there: the test can tell
    assert body(w, 1, :all) =~ "HIDDEN claim"
    refute body(w, 1, :all) =~ "HIDDEN shared"
  end

  # what the body of the case says of each thing, hung from it in every state it can be in
  defp hung(w, things) do
    attach!(w, w.case_id, things)
    body(w)
  end

  test "XN7 a claim goes only in the states search answers with, with its marks and no other words",
       w do
    states =
      ~w(proposed active disputed suspect expired archived rejected historical)a

    for state <- states do
      claim!(w, "claim_#{state}", "projects", "Text of the #{state} one.",
        state: state,
        valid_until: (state == :expired && ~U[2026-12-01 00:00:00Z]) || nil,
        suspicion_causes:
          if(state == :suspect, do: [%{root: "claim_x", kind: :changed}], else: [])
      )
    end

    bytes = hung(w, Enum.map(states, &{:claim, "claim_#{&1}"}))
    claims = Map.new(JSON.decode!(bytes)["case"]["claims"], &{&1["id"], &1})

    assert Enum.sort(Map.keys(claims)) ==
             ~w(claim_active claim_disputed claim_expired claim_suspect)

    for state <- [:proposed, :archived, :rejected, :historical] do
      assert {state, bytes =~ "claim_#{state}"} == {state, false}
      assert {state, bytes =~ "Text of the #{state} one."} == {state, false}
    end

    refute Map.has_key?(claims["claim_active"], "notice")
    assert claims["claim_disputed"]["notice"] == "disputed"

    assert claims["claim_expired"]["notice"] ==
             "expired on 2026-12-01; the owner has not renewed it"

    assert claims["claim_expired"]["valid_until"] == "2026-12-01"
    assert claims["claim_suspect"]["notice"] == "depends on a claim that changed"
    refute bytes =~ "claim_x"
  end

  test "XN7 what search would not answer changes no byte, as if it had never hung", w do
    claim!(w, "claim_ok", "projects", "The fee is 8 percent.")
    plain = hung(w, [{:claim, "claim_ok"}])

    claim!(w, "claim_no", "projects", "Not approved by anyone.", state: :proposed)
    pointer!(w, "pointer_no", "projects", "A retired pointer", "ent_none", state: :retired)
    gap!(w, "gap_no", "projects", "Was dismissed?")
    write(w.d, &w.d.gaps.save(&1, %{w.d.gaps.get(&1, "gap_no") | state: :closed}))
    document!(w, "doc_no", "projects", "Withdrawn offer", status: :retired)

    attach!(w, w.case_id, [
      {:claim, "claim_no"},
      {:pointer, "pointer_no"},
      {:gap, "gap_no"},
      {:document, "doc_no"}
    ])

    assert body(w) == plain
  end

  test "XN7 a gap goes while open, proposed or resolved, a pointer and a document while active",
       w do
    entity!(w, "ent_site", "projects", "Site")

    for state <- [:predicted, :open, :proposed, :resolved, :closed] do
      gap!(w, "gap_#{state}", "projects", "Question of the #{state} one?")
      id = "gap_#{state}"
      write(w.d, &w.d.gaps.save(&1, %{w.d.gaps.get(&1, id) | state: state}))
    end

    for state <- [:proposed, :active, :retired, :rejected],
        do:
          pointer!(w, "pointer_#{state}", "projects", "The #{state} pointer", "ent_site",
            state: state
          )

    for status <- [:active, :retired],
        do: document!(w, "doc_#{status}", "projects", "The #{status} paper", status: status)

    refs =
      Enum.map(~w(predicted open proposed resolved closed), &{:gap, "gap_" <> &1}) ++
        Enum.map(~w(proposed active retired rejected), &{:pointer, "pointer_" <> &1}) ++
        Enum.map(~w(active retired), &{:document, "doc_" <> &1})

    c = JSON.decode!(hung(w, refs))["case"]

    assert Enum.map(c["gaps"], & &1["id"]) == ~w(gap_open gap_proposed gap_resolved)
    assert Enum.map(c["pointers"], & &1["id"]) == ["pointer_active"]
    assert Enum.map(c["documents"], & &1["id"]) == ["doc_active"]
  end

  test "XN7 an e-mail address written anywhere is taken out", w do
    entity!(w, "ent_client", "projects", "Acme (ceo@acme.example)",
      aliases: ["billing+acme@acme.example"],
      external_id: "owner@acme.example"
    )

    link!(w, "ent_client", w.analyse)
    note!(w, w.analyse, 1, "Write to José.Pérez@correo.acme.es, then call.")
    close!(w, w.analyse, "Sent to x_y@acme.co.uk.")

    body = body(w, 1)
    refute body =~ "@"
    assert body =~ "[e-mail removed]"
    assert body =~ "then call."
  end

  test "XN7 the history and the stall name members, never their ids", w do
    write(w.d, fn tx ->
      c = w.d.cases.get(tx, w.case_id)
      at = ~U[2026-12-10 10:00:00.000000Z]
      c = Case.block(c, "pedro", "No permit yet.", "marta", at)
      c = Case.block(c, "planificacion", "Back to the plan.", "marta", at)
      c = Case.stall(c, "planificacion", "ana cannot see area projects", "marta", at)
      w.d.cases.save(tx, c)
    end)

    c = case_of(w)

    assert Enum.map(Enum.filter(c["history"], &(&1["kind"] == "blocked")), & &1["to"]) ==
             ["Pedro Gil", "planificacion"]

    assert c["stalled"]["reason"] == "Ana cannot see area projects"

    assert %{"reason" => "Ana cannot see area projects"} =
             Enum.find(c["history"], &(&1["kind"] == "stalled"))
  end

  test "XN7 a blocked exit keeps the name of its phase, though a member is called the same", w do
    defmodule Homonym do
      @moduledoc false
      def network(scope), do: Tejente.Knowledge.Test.NoticeEdge.network(scope)
      def names(_scope), do: %{"planificacion" => "A member", "pedro" => "Pedro Gil"}
      def case_link(scope, id), do: Tejente.Knowledge.Test.NoticeEdge.case_link(scope, id)
    end

    w = put_in(w.d.notice_edge, Homonym)

    write(w.d, fn tx ->
      c = w.d.cases.get(tx, w.case_id)
      at = ~U[2026-12-10 10:00:00.000000Z]
      # as its blocked exit leaves it, and as a handoff to a member does
      c = Case.block(%{c | phase: "implementacion"}, "planificacion", "Back.", "marta", at)
      c = Case.block(%{c | phase: "analisis"}, "planificacion", "Asked.", "marta", at)
      w.d.cases.save(tx, c)
    end)

    assert Enum.map(Enum.filter(case_of(w)["history"], &(&1["kind"] == "blocked")), & &1["to"]) ==
             ["planificacion", "A member"]
  end

  test "XN7 a case of an area that is not allowed is not composed at all", w do
    assert :dropped =
             Notice.compose(w.d, hd(deliveries(w)), %Endpoint{areas: ["regulations"]})
  end

  test "XN8 above 1 MB the oldest history and the longest texts are cut, and truncated says so",
       w do
    for n <- 1..200, do: note!(w, w.analyse, n, "#{n} " <> String.duplicate("a", 1990))

    works =
      for n <- 1..90,
          do:
            work!(w, "work_big#{n}", "projects", "Big #{n}",
              description: String.duplicate("d", 9000),
              acceptance: String.duplicate("c", 2000)
            )

    attach!(w, w.case_id, Enum.map(works, &{:work, &1}))

    body = body(w)
    assert byte_size(body) <= 1_000_000
    notice = JSON.decode!(body)
    assert notice["truncated"] == true
    assert length(notice["case"]["works"]) == 90
    assert hd(notice["case"]["works"])["title"] == "Big 1"
    # the latest of the history stays
    assert List.last(notice["case"]["history"])["kind"] == "attached"
  end

  test "XN8 a work with more than 200 notes says that the notice is cut", w do
    for n <- 1..200, do: note!(w, w.analyse, n, "Note #{n}.")
    assert %{"truncated" => false, "case" => %{"phases" => [%{"work" => work}]}} = notice(w, 0)
    assert length(work["notes"]) == 200

    note!(w, w.analyse, 201, "Note 201.")
    assert %{"truncated" => true, "case" => %{"phases" => [%{"work" => work}]}} = notice(w, 0)
    assert length(work["notes"]) == 200
    assert List.last(work["notes"])["text"] == "Note 201."
  end

  test "XN8 what is hidden does not make a notice truncated", w do
    before = body(w)

    hidden =
      for n <- 1..100,
          do:
            work!(w, "work_h#{n}", "regulations", "H", description: String.duplicate("z", 20_000))

    attach!(w, w.case_id, Enum.map(hidden, &{:work, &1}))
    assert body(w) == before
  end
end
