defmodule Tejente.Knowledge.Test.BatchedReadsWorld do
  @moduledoc """
  The world whose answers are saved (SPRINT-160, PF18): claims with notices of every kind, pointers over the
  limit and of every state, entities named in a question (one merged twice, one hidden), documents the reader
  may and may not read, open works and gaps. `areas/0` and `actors/0` are what the world is set up with;
  `build/1` writes it and `answers/2` renders what `marta`, `pedro` and `ana` are answered, the same text for
  the same code: ids are sequential and the clock is the one of the world.
  """
  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Claims.Application.{Decide, Propose}
  alias Tejente.Knowledge.Disputes.Application.Dispute
  alias Tejente.Knowledge.Documents.Application.{Deposit, IndexFragments, RetireDocument}
  alias Tejente.Knowledge.Entities.Application.{Create, DeclareType, Merge}
  alias Tejente.Knowledge.Entities.Application.Get, as: EntityGet
  alias Tejente.Knowledge.Entities.Application.Link, as: Hang
  alias Tejente.Knowledge.Gaps.Application.ReportGap
  alias Tejente.Knowledge.Graph.Application.Link, as: GraphLink
  alias Tejente.Knowledge.Pointers.Application.{Link, Retire, Revise, Verify}
  alias Tejente.Knowledge.Pointers.Application.Propose, as: ProposePointer
  alias Tejente.Knowledge.Search.Application.{GetClaim, Search, WhoKnows}
  alias Tejente.Knowledge.Shared.Domain.Area
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.InMemory.Clock
  alias Tejente.Knowledge.Work.Application.Create, as: CreateWork

  @system %{mcp: %{name: "erp-mcp"}, tool: "get_client"}

  @question "Which wool goes in the zone B facade at ERP, Facade desk and Caja negra?"
  @evidence_question "harbour levy quorum meeting minutes"

  def areas do
    Fixture.areas() ++
      [
        %Area{
          id: "secret",
          owner: "role:partner",
          policy: Fixture.policy(level: :open, default_visibility: "role:partner")
        }
      ]
  end

  def actors, do: Fixture.actors()

  # ── the world ──────────────────────────────────────────────────────────────────────────────

  def build(w) do
    w
    |> claims()
    |> entities()
    |> pointers()
    |> hanging()
    |> documents()
  end

  defp run!(use_case, w, actor, cmd) do
    {:ok, r} = use_case.run(w.d, actor, Map.put_new(Map.new(cmd), :request_id, req()))
    r
  end

  # who owns the hidden area writes there herself: the employee of the fixture cannot
  defp claim!(w, "secret", text),
    do: run!(Propose, w, "marta", cmd(area: "secret", text: text)).claim_id

  defp claim!(w, area, text), do: active_claim(w, area: area, text: text)

  defp depend(w, from, to),
    do: run!(GraphLink, w, "marta", %{from: from, to: to, type: :depends_on})

  defp dispute!(w, actor, id, type, reason, against \\ nil) do
    cmd = %{id: id, type: type, reason: reason}
    run!(Dispute, w, actor, if(against, do: Map.put(cmd, :against, against), else: cmd))
  end

  defp decide!(w, actor, id, action, extra \\ %{}) do
    cmd = Map.merge(%{ids: [id], action: action, reason: "Looked at."}, extra)
    %{results: [%{ok: true}]} = run!(Decide, w, actor, cmd)
  end

  defp claims(w) do
    c = %{
      hub: claim!(w, "projects", "Wool of 8 cm goes in the zone B facade at ERP."),
      beds: claim!(w, "projects", "Divide the zone B facade wool square metres by the beds."),
      disputed: claim!(w, "projects", "Zone B facade wool is glued and never pinned."),
      below: claim!(w, "projects", "The zone B facade anchors follow the glued wool."),
      secret: claim!(w, "secret", "Zone B facade wool supplier keeps a secret price."),
      versus: claim!(w, "projects", "Zone B facade wool has no supplier price."),
      shadow: claim!(w, "projects", "The zone B facade wool budget follows the price."),
      both: claim!(w, "projects", "The zone B facade wool order follows glue and price."),
      old: claim!(w, "projects", "Zone B facade wool is ten centimetres thick."),
      rival: claim!(w, "projects", "Zone B facade wool is six centimetres thick."),
      closed: claim!(w, "projects", "Zone B facade wool is stored on the roof."),
      opposite: claim!(w, "projects", "Zone B facade wool is stored in the basement."),
      twice: claim!(w, "projects", "Zone B facade wool is delivered twice a week.")
    }

    depend(w, c.below, c.disputed)
    depend(w, c.shadow, c.secret)
    depend(w, c.both, c.disputed)
    depend(w, c.both, c.secret)

    dispute!(w, "pedro", c.disputed, :doubtful, "The glue figures look old.")
    dispute!(w, "pedro", c.disputed, :doubtful, "A second report of the glue.")
    dispute!(w, "marta", c.versus, :contradiction, "The price is a secret.", c.secret)
    dispute!(w, "pedro", c.below, :doubtful, "The anchors were never checked.")

    # SPRINT-152: one dispute stays open with an archived claim on one side, another is closed
    dispute!(w, "pedro", c.old, :contradiction, "Two thicknesses.", c.rival)
    decide!(w, "marta", c.rival, :archive)

    dispute!(w, "pedro", c.closed, :contradiction, "Two places to store it.", c.opposite)
    decide!(w, "marta", c.opposite, :archive)

    dispute =
      run!(Dispute, w, "pedro", %{id: c.closed, type: :doubtful, reason: "Still two places."})

    decide!(w, "marta", dispute.dispute_id, :approve)

    Map.put(w, :c, c)
  end

  defp entity!(w, area, type, name, fields \\ %{}) do
    cmd =
      Map.merge(%{area: area, type: type, name: name, responsible: "marta"}, Map.new(fields))

    run!(Create, w, "marta", cmd).entity_id
  end

  defp entities(w) do
    for area <- ["projects", "secret"],
        do: run!(DeclareType, w, "marta", %{area: area, name: "sistema", kind: :system})

    e = %{
      erp: entity!(w, "projects", "sistema", "ERP"),
      desk: entity!(w, "projects", "sistema", "Facade desk", aliases: ["mostrador"]),
      crm: entity!(w, "projects", "sistema", "Old CRM"),
      legacy: entity!(w, "projects", "sistema", "Legacy sheet"),
      hidden: entity!(w, "secret", "sistema", "Caja negra")
    }

    Map.put(w, :e, e)
  end

  defp pointer!(w, fields, opts \\ []) do
    area = fields[:area] || "projects"
    hidden? = area == "secret" or fields[:destination] == w.e.hidden
    actor = if hidden?, do: "marta", else: "pedro"

    cmd =
      %{area: "projects", description: "Billing", destination: w.e.erp}
      |> Map.merge(@system)
      |> Map.merge(Map.new(fields))

    id = run!(ProposePointer, w, actor, cmd).pointer_id
    if Keyword.get(opts, :approve, true), do: decide!(w, "marta", id, :approve)
    id
  end

  defp link!(w, pointer, target, note),
    do: run!(Link, w, "marta", %{id: pointer, target: target, use_note: note})

  defp pointers(w) do
    hidden_destination = pointer!(w, name: "Secret till", destination: w.e.hidden)
    hidden_area = pointer!(w, name: "Partner sheet", area: "secret", destination: w.e.hidden)
    on_legacy = pointer!(w, name: "Legacy totals", destination: w.e.legacy)
    on_crm = pointer!(w, name: "CRM totals", destination: w.e.crm)

    many =
      for n <- 1..7,
          do:
            pointer!(w,
              name: "ERP list #{n}",
              destination: if(n == 7, do: w.e.desk, else: w.e.erp)
            )

    [first, second, third, fourth | _] = many
    pending = pointer!(w, [name: "Not yet approved"], approve: false)
    retired = pointer!(w, name: "Retired list")

    for {pointer, n} <-
          Enum.with_index([hidden_destination, hidden_area, on_legacy, on_crm, retired] ++ many) do
      link!(w, pointer, w.c.hub, "Note #{n} for the hub.")
    end

    link!(w, second, w.c.beds, "Only the beds.")
    link!(w, first, w.c.beds, "Then the first one.")
    link!(w, hidden_area, w.c.disputed, "Only partners see this one.")
    link!(w, hidden_destination, w.c.below, "Its destination is hidden.")
    link!(w, third, w.e.erp, "Linked and aimed at it.")
    link!(w, on_crm, w.e.desk, "The desk uses the CRM.")
    link!(w, fourth, w.e.desk, "The desk uses the fourth.")
    link!(w, hidden_area, w.e.desk, "Hidden from others.")

    run!(Retire, w, "marta", %{id: retired, reason: "Not used."})

    # the chain legacy -> crm -> erp: what pointed at an absorbed entity is of the survivor
    run!(Merge, w, "marta", %{from: w.e.legacy, into: w.e.crm, reason: "The same sheet."})
    run!(Merge, w, "marta", %{from: w.e.crm, into: w.e.erp, reason: "The same system."})

    # a revision approved over the first one, and another that waits
    revision =
      run!(Revise, w, "pedro", %{id: second, procedure: "Read the second total.", tool: "v2"})

    decide!(w, "marta", revision.revision_id, :approve)
    run!(Revise, w, "pedro", %{id: first, tool: "not_yet"})

    # everything verified long ago is stale but what is verified now; one is broken
    Clock.advance_days(w.env, w.d.config.pointer_freshness_days + 1)
    run!(Verify, w, "marta", %{id: second, outcome: :ok})
    run!(Verify, w, "marta", %{id: third, outcome: :broken, reason: "The sheet moved."})

    Map.put(w, :p, %{many: many, pending: pending, retired: retired})
  end

  defp hang!(w, entity, target), do: run!(Hang, w, "marta", %{id: entity, target: target})

  defp work!(w, area, title, claim) do
    cmd = %{
      area: area,
      title: title,
      assignees: ["marta"],
      links: [%{type: :claim, id: claim}]
    }

    run!(CreateWork, w, "marta", cmd).work_id
  end

  defp gap!(w, area, question),
    do: run!(ReportGap, w, "marta", %{question: question, suggested_area: area}).gap_id

  defp hanging(w) do
    works = [
      work!(w, "projects", "Review the zone B facade wool", w.c.hub),
      work!(w, "secret", "Renegotiate the wool price", w.c.secret),
      work!(w, "projects", "Measure the beds", w.c.beds)
    ]

    gaps = [
      gap!(w, "projects", "Who signs the zone B facade annex?"),
      gap!(w, "secret", "What margin has the secret price?")
    ]

    targets = [w.c.hub, w.c.secret, w.c.disputed, w.c.beds] ++ works ++ gaps
    for target <- targets, do: hang!(w, w.e.erp, target)
    for target <- Enum.reverse(targets), do: hang!(w, w.e.desk, target)
    hang!(w, w.e.hidden, w.c.hub)

    w
  end

  defp deposit!(w, actor, fields) do
    cmd = Map.merge(%{request_id: req(), area: "projects"}, Map.new(fields))
    {:ok, %{document_id: id}} = Deposit.run(w.d, actor, cmd, %{key: "muse"})
    id
  end

  defp index!(w, id, version, texts) do
    {:ok, _} = IndexFragments.run(w.d, %{document_id: id}, version, Enum.map(texts, &%{text: &1}))
  end

  defp evidences(w, document, claim, area) do
    for fragment <- w.d.fragments.list_document(w.d.scope, document) do
      :ok =
        w.d.uow.in_area(w.d.scope, area, fn tx ->
          w.d.fragments.link(tx, claim, fragment.id, fragment.text)
        end)
    end
  end

  # a document with `text` as its pages, taken into evidence of `claim`
  defp document!(w, actor, title, area, texts, claim, fields \\ %{}) do
    fields = Map.merge(%{area: area, title: title, text: Enum.join(texts, "\n\n")}, fields)
    id = deposit!(w, actor, fields)
    index!(w, id, 1, texts)
    if claim, do: evidences(w, id, claim, area)
    id
  end

  defp documents(w) do
    page = &"#{&1} harbour levy quorum meeting minutes"

    open =
      document!(w, "pedro", "Minutes", "projects", [page.("First"), page.("Second")], w.c.hub)

    shared =
      document!(w, "marta", "Shared minutes", "projects", [page.("Shared")], w.c.hub, %{
        share_with: ["ana"]
      })

    secret = document!(w, "marta", "Secret minutes", "secret", [page.("Secret")], w.c.hub)
    retired = document!(w, "pedro", "Old minutes", "projects", [page.("Retired")], w.c.hub)
    run!(RetireDocument, w, "marta", %{document_id: retired})

    versions =
      document!(w, "pedro", "Changing minutes", "projects", [page.("Draft")], w.c.hub)

    deposit!(w, "pedro", %{
      document_id: versions,
      title: "Changing minutes",
      text: page.("Final")
    })

    index!(w, versions, 2, [page.("Final")])

    # what it evidences is archived: it stops answering
    stale = document!(w, "pedro", "Archived minutes", "projects", [page.("Archived")], w.c.rival)
    loose = document!(w, "pedro", "Loose minutes", "projects", [page.("Loose")], nil)

    Map.put(w, :docs, [open, shared, secret, retired, versions, stale, loose])
  end

  # ── what is answered ───────────────────────────────────────────────────────────────────────

  @doc "The answers of `search`, `who_knows`, `get_claim` and the card of each entity, as text."
  def answers(w) do
    for actor <- ["marta", "pedro", "ana"], {name, answer} <- calls(w, actor), into: "" do
      "## #{actor} #{name}\n#{render(answer)}\n\n"
    end
  end

  defp calls(w, actor) do
    searches = [
      {"search", %{question: @question, limit: 50}, %{}},
      {"search of three", %{question: @question, limit: 3}, %{}},
      {"search with related", %{question: @question, limit: 50}, %{related: true}},
      {"search of evidence", %{question: @evidence_question, limit: 50}, %{}},
      {"search of evidence with related", %{question: @evidence_question}, %{related: true}}
    ]

    searched =
      for {name, cmd, opts} <- searches, do: {name, Search.run(w.d, actor, cmd, opts)}

    who = {"who_knows", WhoKnows.run(w.d, actor, %{question: @question})}

    claims =
      for {name, id} <- Enum.sort(w.c),
          do: {"get_claim #{name}", GetClaim.run(w.d, actor, %{id: id, include_evidence: true})}

    cards =
      for {name, id} <- Enum.sort(w.e),
          do: {"entity get #{name}", EntityGet.run(w.d, actor, %{id: id})}

    searched ++ [who] ++ claims ++ cards
  end

  @doc "An answer as text: floats rounded, so that the last bits of a score are not part of it."
  def render(answer),
    do:
      answer
      |> rounded()
      |> inspect(
        pretty: true,
        width: 100,
        limit: :infinity,
        printable_limit: :infinity,
        custom_options: [sort_maps: true]
      )

  defp rounded(value) when is_float(value), do: Float.round(value, 6)
  defp rounded(%module{} = value) when module in [DateTime, Date, MapSet], do: value

  defp rounded(%module{} = value),
    do: {module, value |> Map.from_struct() |> rounded()}

  defp rounded(value) when is_map(value),
    do: Map.new(value, fn {k, v} -> {k, rounded(v)} end)

  defp rounded(value) when is_list(value), do: Enum.map(value, &rounded/1)

  defp rounded(value) when is_tuple(value),
    do: value |> Tuple.to_list() |> rounded() |> List.to_tuple()

  defp rounded(value), do: value
end
