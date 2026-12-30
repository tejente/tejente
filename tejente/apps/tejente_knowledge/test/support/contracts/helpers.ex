defmodule Tejente.Knowledge.Test.Contracts.Helpers do
  @moduledoc "Builders and helpers of the contract suite."
  import ExUnit.Assertions

  alias Tejente.Knowledge.Claims.Domain.Claim
  alias Tejente.Knowledge.Disputes.Domain.Dispute
  alias Tejente.Knowledge.Gaps.Domain.Gap
  alias Tejente.Knowledge.Ingest.Domain.ImportJob
  alias Tejente.Knowledge.Subscriptions.Domain.Subscription

  def req, do: "req-#{System.unique_integer([:positive, :monotonic])}"

  def assert_answer_counts(a) do
    for entry <- [
          usage(result_ids: ["claim_1", "claim_2"], answered: true),
          usage(result_ids: ["claim_1"], answered: true, at: day(12)),
          usage(result_ids: ["claim_1"], answered: false),
          usage(result_ids: ["claim_1"], answered: true, kind: :audit)
        ],
        do: :ok = a.d.usage.record(a.d.scope, entry)

    assert a.d.usage.answer_counts(a.d.scope, day(1)) == %{"claim_1" => 2, "claim_2" => 1}
    assert a.d.usage.answer_counts(a.d.scope, day(11)) == %{"claim_1" => 1}
  end

  def assert_first_of(a) do
    append(a, [
      event("event_1", stream: "claim:a", type: "SourceCaptured"),
      event("event_2", stream: "claim:a", type: "ProposalCreated"),
      event("event_3", stream: "claim:b", type: "ProposalCreated"),
      event("event_4", stream: "claim:b", type: "ProposalCreated")
    ])

    first = &(a.d.events.first_of(a.d.scope, &1, &2) |> Map.new(fn {k, e} -> {k, e.id} end))

    assert first.(["claim:a", "claim:b", "claim:c"], nil) ==
             %{"claim:a" => "event_1", "claim:b" => "event_3"}

    assert first.(["claim:a"], ["ProposalCreated"]) == %{"claim:a" => "event_2"}
    assert first.([], nil) == %{}
  end

  def day(n), do: DateTime.new!(Date.new!(2026, 12, n), ~T[10:00:00], "Etc/UTC")
  def at, do: ~U[2026-12-10 10:00:00Z]

  def ids(items), do: Enum.map(items, & &1.id)

  @doc "A write that holds its areas for 30 ms, recording when it enters and leaves."
  def timed_write(a, trace, name, areas) do
    a.d.uow.in_areas(a.d.scope, areas, fn _tx ->
      Agent.update(trace, &(&1 ++ ["#{name} in"]))
      Process.sleep(30)
      Agent.update(trace, &(&1 ++ ["#{name} out"]))
    end)
  end

  def write(a, work), do: a.d.uow.in_area(a.d.scope, "regulations", work)

  def event(id, fields \\ []) do
    Map.merge(
      %{
        id: id,
        type: "ClaimPublished",
        at: at(),
        actor: "luis",
        area: "regulations",
        stream: "claim:claim_1",
        data: %{}
      },
      Map.new(fields)
    )
  end

  def append(a, events), do: write(a, &a.d.events.append(&1, events))
  def read(a, filter \\ %{}), do: a.d.events.read(a.d.scope, filter) |> Enum.to_list()

  def claim(id, fields \\ []) do
    struct!(
      Claim,
      Keyword.merge(
        [
          id: id,
          version: 1,
          text: "Text of #{id}",
          type: :fact,
          kind: :claim,
          area: "regulations",
          context: ["project:x"],
          scope: %{country: "ES"},
          owner: "role:technical-architect",
          source: %{
            mode: :hybrid,
            location: "drive://a.pdf",
            excerpt_fingerprint: "sha256:1",
            captured_at: day(1)
          },
          valid_from: day(1),
          state: :active,
          suspicion_causes: [],
          visibility: "internal",
          author: "pedro",
          origin: :manual
        ],
        fields
      )
    )
  end

  def save_claims(a, claims),
    do: write(a, fn tx -> for c <- claims, do: :ok = a.d.claims.save(tx, c) end)

  def gap(id, fields \\ []) do
    struct!(
      Gap,
      Keyword.merge(
        [
          id: id,
          question: "?",
          vector: [1, 0],
          vector_model: "m",
          area: "regulations",
          kind: :real,
          state: :open,
          requesters: ["pedro"],
          count: 1
        ],
        fields
      )
    )
  end

  def dispute(id, fields \\ []) do
    struct!(
      Dispute,
      Keyword.merge(
        [
          id: id,
          claim: "claim_1",
          type: :doubtful,
          reasons: ["why"],
          reporters: ["pedro"],
          previous_state: :active,
          escalates_at: day(20),
          escalation_level: 0,
          open: true
        ],
        fields
      )
    )
  end

  @doc "Unit vector along one axis, sized like the test embedder."
  def axis(i), do: for(n <- 0..63, do: if(n == i, do: 1.0, else: 0.0))

  @doc "Unit vector in the first two axes, sized like the test embedder."
  def at_angle(degrees) do
    r = degrees * :math.pi() / 180
    [:math.cos(r), :math.sin(r)] ++ List.duplicate(0.0, 62)
  end

  def query(i, areas \\ nil) do
    base = %{query: "wool", vector: axis(i), model: "m"}
    if areas, do: Map.put(base, :areas, areas), else: base
  end

  def sub(id, target, fields \\ []),
    do:
      struct!(
        Subscription,
        Keyword.merge(
          [id: id, recipient: "pedro", target: target, events: [:change], until: day(20)],
          fields
        )
      )

  def save_subs(a, subs),
    do: write(a, fn tx -> for s <- subs, do: :ok = a.d.subscriptions.save(tx, s) end)

  def item(id),
    do: %{
      id: id,
      recipient: "luis",
      summary: id,
      enqueued_at: day(10),
      about: "claim_1",
      event: %{
        id: "event_1",
        type: "ClaimPublished",
        at: day(10),
        actor: "pedro",
        stream: "claim:claim_1",
        data: %{at: day(1)}
      }
    }

  def job(id, status),
    do: %ImportJob{
      id: id,
      area: "regulations",
      actor: "luis",
      mode: :once,
      status: status,
      location: "drive://a.pdf",
      context: [],
      next_segment: 0,
      segments: [%{text: "x"}],
      counts: %{proposed: 0, duplicates: 0, updates: 0, deviated: 0, dropped: 0},
      attempts: 0,
      created_at: day(10)
    }

  def usage(fields \\ []),
    do:
      Map.merge(
        %{at: day(10), actor: "pedro", question: "q", answered: false, result_ids: []},
        Map.new(fields)
      )

  def dep(from, to, type \\ :depends_on), do: %{from: from, to: to, type: type}

  def add_edges(a, edges),
    do: write(a, fn tx -> for e <- edges, do: :ok = a.d.graph.add(tx, e) end)

  @doc "b and c depend on a; d depends on b and c; e uses d."
  def diamond(a) do
    add_edges(a, [
      dep("b", "a"),
      dep("c", "a"),
      dep("d", "b"),
      dep("d", "c"),
      dep("e", "d", :uses)
    ])

    a
  end

  def walk(a, start, direction, depth, types \\ nil),
    do: a.d.graph.walk(a.d.scope, start, %{direction: direction, depth: depth, types: types})

  def vector_index(a) do
    write(a, fn tx ->
      :ok =
        a.d.vectors.upsert(tx, "far", at_angle(80), %{
          area: "regulations",
          kind: :claim,
          model: "m"
        })

      :ok =
        a.d.vectors.upsert(tx, "near", at_angle(10), %{area: "projects", kind: :claim, model: "m"})

      :ok = a.d.vectors.upsert(tx, "gap", at_angle(0), %{kind: :gap, model: "m"})
    end)

    a
  end

  def alias_row(a, id, claim_id, area \\ "regulations") do
    write(a, fn tx ->
      :ok =
        a.d.lexical.upsert(tx, id, "words", %{
          area: area,
          kind: :claim,
          claim_id: claim_id,
          origin: :alias,
          version: 1
        })
    end)
  end

  def lexical_index(a) do
    write(a, fn tx ->
      :ok =
        a.d.lexical.upsert(
          tx,
          "wool",
          "Fachada ventilada: aislamiento de lana mineral, 8 cm.",
          %{area: "building-solutions", kind: :claim}
        )

      :ok =
        a.d.lexical.upsert(tx, "norm", "CTE DB-HE: transmitancia máxima 0.41 en zona B.", %{
          area: "regulations",
          kind: :claim
        })
    end)

    a
  end

  @doc "The scope of a second network of the same world, to check that networks do not see each other."
  def other_scope(a) do
    scope = Tejente.Knowledge.Shared.Domain.Scope.new("other", a.d.scope.handle)

    if is_pid(scope.handle) and
         Tejente.Knowledge.Test.InMemory.Env.get(scope.handle, &is_nil(&1.networks["other"])),
       do:
         Tejente.Knowledge.Test.InMemory.Env.add_network(scope.handle, "other", %{
           areas: [],
           actors: []
         })

    scope
  end

  @doc "A tray of the pending source."
  def tray(key_id, fields \\ []) do
    struct!(
      Tejente.Knowledge.Pending.Domain.Tray,
      Keyword.merge([key_id: key_id, actor_id: "ana", key_name: "claude"], fields)
    )
  end

  @doc "An item of a pending tray."
  def tray_item(type, id, fields \\ []) do
    struct!(
      Tejente.Knowledge.Pending.Domain.Item,
      Keyword.merge([type: type, id: id, since: day(1), urgency: :normal], fields)
    )
  end

  @doc """
  The term with every date as microseconds since the epoch: a column keeps microseconds, so the same instant
  comes back as `~U[...00.000000Z]`, which is not `==` to `~U[...00Z]`.
  """
  def same_instants(%DateTime{} = at), do: DateTime.to_unix(at, :microsecond)

  def same_instants(%_{} = struct),
    do: struct |> Map.from_struct() |> same_instants() |> then(&{struct.__struct__, &1})

  def same_instants(map) when is_map(map),
    do: Map.new(map, fn {k, v} -> {k, same_instants(v)} end)

  def same_instants(list) when is_list(list), do: Enum.map(list, &same_instants/1)
  def same_instants(other), do: other

  @doc "A work."
  def work(id, fields \\ []) do
    struct!(
      Tejente.Knowledge.Work.Domain.Work,
      Keyword.merge(
        [
          id: id,
          area: "regulations",
          title: id,
          author: "marta",
          created_at: day(1),
          updated_at: day(1)
        ],
        fields
      )
    )
  end

  @doc "The note number `n` of a work."
  def work_note(work_id, n, fields \\ []) do
    struct!(
      Tejente.Knowledge.Work.Domain.WorkNote,
      Keyword.merge(
        [
          id: "note_#{work_id}_#{n}",
          work_id: work_id,
          n: n,
          author: "ana",
          text: "Note #{n}",
          at: day(2)
        ],
        fields
      )
    )
  end

  @doc "`work_id` waits for `depends_on`."
  def dependency(work_id, depends_on, fields \\ []) do
    struct!(
      Tejente.Knowledge.Work.Domain.Dependency,
      Keyword.merge(
        [
          id: "dep_#{work_id}_#{depends_on}",
          work_id: work_id,
          depends_on: depends_on,
          added_by: "ana",
          added_at: day(2)
        ],
        fields
      )
    )
  end

  @doc "A handoff."
  def handoff(id, fields \\ []) do
    struct!(
      Tejente.Knowledge.Handoffs.Domain.Handoff,
      Keyword.merge(
        [
          id: id,
          sender: "marta",
          to: "ana",
          anchor: "claim_1",
          area: "regulations",
          created_at: day(1),
          expires_at: day(20)
        ],
        fields
      )
    )
  end

  @doc "An access request."
  def access_request(id, fields \\ []) do
    struct!(
      Tejente.Knowledge.AccessRequests.Domain.AccessRequest,
      Keyword.merge(
        [
          id: id,
          area: "regulations",
          requester: "pedro",
          reason: "I need it",
          level: :read,
          created_at: day(1)
        ],
        fields
      )
    )
  end

  @doc "An access grant."
  def access_grant(id, fields \\ []) do
    struct!(
      Tejente.Knowledge.AccessRequests.Domain.AccessGrant,
      Keyword.merge(
        [
          id: id,
          area: "regulations",
          beneficiary: "pedro",
          level: :read,
          granted_by: "luis",
          granted_at: day(2),
          request: "request_1"
        ],
        fields
      )
    )
  end

  @doc "A document in custody."
  def document(id, fields \\ []) do
    struct!(
      Tejente.Knowledge.Documents.Domain.Document,
      Keyword.merge([id: id, area: "regulations", title: id, depositor: "marta"], fields)
    )
  end

  @doc "A skill."
  def skill(id, fields \\ []) do
    struct!(
      Tejente.Knowledge.Skills.Domain.Skill,
      Keyword.merge(
        [
          id: id,
          area: "regulations",
          name: "name-#{id}",
          created_by: "marta",
          created_at: day(1)
        ],
        fields
      )
    )
  end

  @doc "A version of a skill."
  def skill_version(id, fields \\ []) do
    struct!(
      Tejente.Knowledge.Skills.Domain.SkillVersion,
      Keyword.merge(
        [
          id: id,
          skill_id: "s1",
          area: "regulations",
          version: "1.0.0",
          package: %{text: "do it", name: "SKILL.md", size: 5},
          publisher: "marta",
          published_at: day(1)
        ],
        fields
      )
    )
  end

  @doc "What an agent carries of a skill."
  def skill_install(id, fields \\ []) do
    struct!(
      Tejente.Knowledge.Skills.Domain.SkillInstall,
      Keyword.merge(
        [
          id: id,
          skill_id: "s1",
          area: "regulations",
          actor: "ana",
          key_id: "k-1",
          key_name: "claude",
          created_at: day(1)
        ],
        fields
      )
    )
  end

  @doc "A refusal of the network skill."
  def refusal(fields \\ []),
    do:
      Map.merge(
        %{skill_id: "s1", actor: "ana", key_id: "k-1", core: 1, at: day(3)},
        Map.new(fields)
      )

  @doc "A pointer."
  def pointer(id, fields \\ []) do
    struct!(
      Tejente.Knowledge.Pointers.Domain.Pointer,
      Keyword.merge(
        [
          id: id,
          area: "regulations",
          name: id,
          description: "Where it is.",
          destination: "entity_1",
          proposer: "marta",
          created_at: day(1)
        ],
        fields
      )
    )
  end

  @doc "A revision of a pointer."
  def pointer_revision(id, fields \\ []) do
    struct!(
      Tejente.Knowledge.Pointers.Domain.PointerRevision,
      Keyword.merge(
        [id: id, pointer_id: "p1", area: "regulations", author: "marta", created_at: day(1)],
        fields
      )
    )
  end

  @doc "A link of a claim or an entity to a pointer."
  def pointer_link(pointer_id, from_id, note \\ "use it", type \\ :claim) do
    %Tejente.Knowledge.Pointers.Domain.PointerLink{
      pointer_id: pointer_id,
      from_type: type,
      from_id: from_id,
      use_note: note
    }
  end

  @doc "A workflow."
  def workflow(id, fields \\ []) do
    struct!(
      Tejente.Knowledge.Workflows.Domain.Workflow,
      Keyword.merge(
        [id: id, area: "regulations", author: "marta", created_at: day(1), updated_at: day(1)],
        fields
      )
    )
  end

  @doc "A version of a workflow."
  def workflow_version(id, fields \\ []) do
    struct!(
      Tejente.Knowledge.Workflows.Domain.WorkflowVersion,
      Keyword.merge(
        [
          id: id,
          workflow_id: "f1",
          area: "regulations",
          number: 1,
          name: id,
          phases: [phase("draft")],
          author: "marta",
          created_at: day(1)
        ],
        fields
      )
    )
  end

  @doc "A phase of a workflow."
  def phase(name, fields \\ []) do
    struct!(
      Tejente.Knowledge.Workflows.Domain.Phase,
      Keyword.merge(
        [
          name: name,
          responsible: %{person: "ana"},
          closes: "it is done",
          work_title: name,
          work_description: "Do #{name}"
        ],
        fields
      )
    )
  end

  @doc "A case."
  def stored_case(id, fields \\ []) do
    struct!(
      Tejente.Knowledge.Cases.Domain.Case,
      Keyword.merge(
        [
          id: id,
          area: "regulations",
          workflow_id: "f1",
          version_id: "v1",
          version: 1,
          name: id,
          author: "marta",
          created_at: day(1),
          updated_at: day(1),
          phase: "draft"
        ],
        fields
      )
    )
  end

  @doc "A fragment of one version of a document."
  def fragment(document_id, version, position, fields \\ []) do
    struct!(
      Tejente.Knowledge.Documents.Domain.Fragment,
      Keyword.merge(
        [
          id: "#{document_id}:v#{version}:#{position}",
          document_id: document_id,
          version: version,
          version_sha256: "sha-#{version}",
          position: position,
          area: "regulations",
          text: "Segment #{position}",
          text_hash: "hash-#{position}",
          vector_id: "vec-#{position}"
        ],
        fields
      )
    )
  end

  @doc "An entity."
  def entity(id, fields \\ []) do
    struct!(
      Tejente.Knowledge.Entities.Domain.Entity,
      Keyword.merge(
        [
          id: id,
          area: "projects",
          type: "client",
          kind: :generic,
          name: "Name #{id}",
          author: "marta",
          created_at: day(1)
        ],
        fields
      )
    )
  end

  @doc "A type of entity."
  def entity_type(name, fields \\ []) do
    struct!(
      Tejente.Knowledge.Entities.Domain.EntityType,
      Keyword.merge(
        [area: "projects", name: name, kind: :generic, declared_by: "marta", declared_at: day(1)],
        fields
      )
    )
  end

  @doc "The tombstone of a deleted entity."
  def tombstone(id, fields \\ []) do
    struct!(
      Tejente.Knowledge.Entities.Domain.EntityTombstone,
      Keyword.merge(
        [id: id, type: "client", area: "projects", by: "marta", at: day(2), reason: "gone"],
        fields
      )
    )
  end

  @doc "A call to a model, as the metering records it."
  def ai_call(cost, fields \\ []) do
    Map.merge(
      %{
        at: day(10),
        kind: "chat",
        operation: "ask",
        model: "m",
        cost: Decimal.new(cost),
        cost_source: "provider",
        status: "ok"
      },
      Map.new(fields)
    )
  end

  @doc "Claims `c2` and `c10` in `regulations`, each with its wording and its phrasings, in one of the indexes."
  def claim_rows(a, index) do
    write(a, fn tx ->
      for {id, claim, origin} <- [
            {"c2", "c2", :text},
            {"c2#q1", "c2", :alias},
            {"c2#q2", "c2", :alias},
            {"c10", "c10", :text},
            {"c10#q1", "c10", :alias}
          ] do
        meta = %{area: "regulations", kind: :claim, claim_id: claim, origin: origin, version: 1}
        :ok = claim_row(a, index, tx, id, meta)
      end
    end)

    a
  end

  defp claim_row(a, :vectors, tx, id, meta),
    do: a.d.vectors.upsert(tx, id, at_angle(10), Map.put(meta, :model, "m"))

  defp claim_row(a, :lexical, tx, id, meta), do: a.d.lexical.upsert(tx, id, "wool of #{id}", meta)

  @doc """
  Runs `work` in a transaction that must be refused for `reason`, so that it is discarded. `reason` is the name of
  the unique index: Postgres names it in its error and the double in its message.
  """
  def form(id, fields \\ []) do
    struct!(
      %Tejente.Knowledge.Forms.Domain.Form{
        id: id,
        area: "regulations",
        author: "luis",
        name: "Holidays",
        created_at: at(),
        updated_at: at(),
        draft: 1
      },
      fields
    )
  end

  def form_version(form_id, number, fields \\ []) do
    struct!(
      %Tejente.Knowledge.Forms.Domain.FormVersion{
        form_id: form_id,
        number: number,
        area: "regulations",
        name: "Holidays",
        author: "luis",
        created_at: at(),
        fields: [
          %Tejente.Knowledge.Forms.Domain.Field{
            key: "who",
            label: "Who",
            type: :option,
            options: ["a", "b"],
            required: true
          }
        ]
      },
      fields
    )
  end

  def submission(id, fields \\ []) do
    struct!(
      %Tejente.Knowledge.Forms.Domain.Submission{
        id: id,
        form_id: "form_1",
        version: 1,
        area: "regulations",
        origin: :agent,
        submitted_by: "ana",
        submitted_at: at(),
        data: %{"who" => "a", "n" => 1.5, "ok" => false}
      },
      fields
    )
  end

  def form_link(id, fields \\ []) do
    struct!(
      %Tejente.Knowledge.Forms.Domain.FormLink{
        id: id,
        form_id: "form_1",
        area: "regulations",
        name: "Website",
        token_hash: :crypto.hash(:sha256, id),
        created_by: "boss",
        created_at: at()
      },
      fields
    )
  end

  def form_day(sent), do: %{sent: sent, told_near: false, told_full: false}

  def assert_refused(a, reason, work) do
    result =
      try do
        write(a, work)
        "saved"
      rescue
        e -> Exception.message(e)
      end

    assert result =~ reason
  end
end
