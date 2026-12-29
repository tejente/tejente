defmodule Tejente.Knowledge.Test.ReviewReadsWorld do
  @moduledoc """
  The world whose answers are saved (SPRINT-161, PF27): everything the review queue, `list_pending`, the
  skills, `explore` and `pending` list, some of it hidden from some of the actors. `areas/0` and `actors/0`
  are what the world is set up with; `build/1` writes it and `answers/1` renders what `marta`, `pedro`, `ana`
  and `luis` are answered, the same text for the same code: ids are sequential and the clock is the one of
  the world. `explore likely_gaps` saves predictions, so the order of the calls is part of the answers.
  """
  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.AccessRequests.Domain.AccessRequest
  alias Tejente.Knowledge.Claims.Application.{Decide, MoveClaim, Propose}
  alias Tejente.Knowledge.Disputes.Application.Dispute
  alias Tejente.Knowledge.Entities.Application.{Create, DeclareType}
  alias Tejente.Knowledge.Gaps.Application.ReportGap
  alias Tejente.Knowledge.Graph.Application.Link, as: GraphLink
  alias Tejente.Knowledge.Handoffs.Application.Send
  alias Tejente.Knowledge.Ingest.Domain.ImportJob
  alias Tejente.Knowledge.Pending.Application.{ApplyChanges, Pending, Sources}
  alias Tejente.Knowledge.Pointers.Application.Propose, as: ProposePointer
  alias Tejente.Knowledge.Pointers.Application.{Revise, Verify}
  alias Tejente.Knowledge.Search.Application.{Explore, ListPending, Search}
  alias Tejente.Knowledge.Shared.Domain.{Area, TargetKind}

  alias Tejente.Knowledge.Skills.Application.{
    Archive,
    Install,
    List,
    Panel,
    Publish,
    Report,
    Retire
  }

  alias Tejente.Knowledge.Test.BatchedReadsWorld
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.InMemory.Clock
  alias Tejente.Knowledge.Work.Application.Create, as: CreateWork

  @readers ["marta", "pedro", "ana", "luis"]
  @permissions Enum.map(Sources.all(), & &1.permission())
  @system %{mcp: %{name: "erp-mcp"}, tool: "get_client"}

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
    |> skills()
    |> pointers()
    |> proposals()
    |> questions()
    |> around()
    |> asked_lately()
  end

  defp run!(use_case, w, actor, cmd, opts \\ %{}) do
    cmd = Map.put_new(Map.new(cmd), :request_id, req())

    case use_case.run(w.d, actor, cmd, opts) do
      {:ok, r} -> r
      {:error, e} -> raise "#{inspect(use_case)} #{actor}: #{inspect(e)}"
    end
  end

  defp decide!(w, actor, id, action, extra \\ %{}) do
    cmd = Map.merge(%{ids: [id], action: action, reason: "Looked at."}, extra)
    %{results: [%{ok: true}]} = run!(Decide, w, actor, cmd)
  end

  defp propose!(w, actor, fields, opts \\ %{}),
    do: run!(Propose, w, actor, cmd(fields), opts)

  defp claim!(w, "secret", text),
    do: propose!(w, "marta", area: "secret", text: text).claim_id

  defp claim!(w, area, text), do: active_claim(w, area: area, text: text)

  defp depend(w, from, to),
    do: run!(GraphLink, w, "marta", %{from: from, to: to, type: :depends_on})

  defp dispute!(w, actor, id, type, reason, against \\ nil) do
    cmd = %{id: id, type: type, reason: reason}
    run!(Dispute, w, actor, if(against, do: Map.put(cmd, :against, against), else: cmd))
  end

  @topics ~w(crane scaffold mortar gutter lintel plinth)

  defp claims(w) do
    per_area =
      for area <- ["projects", "building-solutions", "regulations", "secret"], into: %{} do
        ids =
          for {topic, i} <- Enum.with_index(@topics) do
            claim!(w, area, "The #{topic} wall of #{area} is #{i + 2} metres high.")
          end

        {area, ids}
      end

    [hub, beds, disputed, below, old, rival] = per_area["projects"]
    [b1, b2, b3 | _] = per_area["building-solutions"]
    [r1 | _] = per_area["regulations"]
    [s1, s2 | _] = per_area["secret"]

    depend(w, beds, hub)
    depend(w, below, disputed)
    depend(w, b2, b1)
    depend(w, b3, b1)
    depend(w, s2, hub)
    depend(w, hub, r1)
    depend(w, s1, b1)
    depend(w, old, b2)

    dispute!(w, "pedro", disputed, :doubtful, "The figures look old.")
    dispute!(w, "marta", old, :contradiction, "The height is a secret.", s1)
    dispute!(w, "pedro", b3, :doubtful, "Never measured.")
    dispute!(w, "pedro", rival, :duplicate, "The same wall twice.", hub)
    dispute!(w, "pedro", b1, :duplicate, "Said before.", b2)
    decide!(w, "marta", hub, :archive)

    Map.put(w, :c, per_area)
  end

  defp skill_text(name, version),
    do: "---\nname: #{name}\ndescription: #{name}\n---\nSteps #{version}."

  defp publish!(w, actor, area, name, version) do
    r =
      run!(Publish, w, actor, %{
        area: area,
        name: name,
        version: version,
        text: skill_text(name, version),
        confirm: true
      })

    Map.put(r, :sha, TargetKind.fingerprint(skill_text(name, version)))
  end

  @keys [%{key: "claude", key_id: "k-claude"}, %{key: "muse", key_id: "k-muse"}]

  defp report!(w, actor, area, name, version, sha, key) do
    cmd = %{area: area, name: name, version: version, sha256: sha}
    run!(Report, w, actor, cmd, key)
  end

  defp skills(w) do
    [claude, muse] = @keys

    for {area, owner, name} <- [
          {"projects", "marta", "review-plans"},
          {"projects", "marta", "measure-walls"},
          {"building-solutions", "ana", "close-settlement"},
          {"secret", "marta", "secret-prices"},
          {"regulations", "luis", "read-norms"}
        ] do
      first = publish!(w, "pedro_or_owner" |> author(area, owner), area, name, "1.0.0")

      level =
        if name == "review-plans",
          do: %{level: :required, audience: %{people: ["pedro", "ana"]}},
          else: %{}

      decide!(w, owner, first.version_id, :approve, level)
      report!(w, owner, area, name, "1.0.0", first.sha, claude)
      run!(Install, w, owner, %{area: area, name: name}, muse)

      if name != "secret-prices" and name != "read-norms" do
        report!(w, "ana", area, name, "1.0.0", first.sha, claude)
        second = publish!(w, author("pedro_or_owner", area, owner), area, name, "2.0.0")
        decide!(w, owner, second.version_id, :approve)
        publish!(w, author("pedro_or_owner", area, owner), area, name, "3.0.0")
      else
        publish!(w, author("pedro_or_owner", area, owner), area, name, "1.1.0")
      end
    end

    fresh = publish!(w, "pedro", "projects", "never-approved", "0.1.0")

    run!(Retire, w, "marta", %{
      area: "projects",
      name: "measure-walls",
      version: "2.0.0",
      reason: "Wrong."
    })

    run!(Archive, w, "ana", %{area: "building-solutions", name: "close-settlement"})
    Map.put(w, :fresh, fresh)
  end

  # who owns the hidden area publishes there herself
  defp author(_default, "secret", owner), do: owner
  defp author(_default, _area, _owner), do: "pedro"

  defp entity!(w, area, name) do
    run!(Create, w, "marta", %{area: area, type: "sistema", name: name, responsible: "marta"}).entity_id
  end

  defp pointer!(w, actor, area, name, destination, approve?) do
    cmd =
      Map.merge(
        %{area: area, name: name, description: name, destination: destination},
        @system
      )

    id = run!(ProposePointer, w, actor, cmd).pointer_id
    owner = if area == "building-solutions", do: "ana", else: "marta"
    if approve?, do: decide!(w, owner, id, :approve)
    id
  end

  defp pointers(w) do
    for area <- ["projects", "secret", "building-solutions"] do
      owner = if area == "building-solutions", do: "ana", else: "marta"
      run!(DeclareType, w, owner, %{area: area, name: "sistema", kind: :system})
    end

    erp = entity!(w, "projects", "ERP")
    hidden = entity!(w, "secret", "Caja negra")

    healthy =
      for n <- 1..3, do: pointer!(w, "pedro", "projects", "List #{n}", erp, true)

    _hidden = pointer!(w, "marta", "projects", "Hidden till", hidden, true)
    _waiting = pointer!(w, "pedro", "projects", "Waiting sheet", erp, false)
    _waiting2 = pointer!(w, "pedro", "building-solutions", "Waiting board", erp, false)
    _private = pointer!(w, "marta", "secret", "Partner sheet", hidden, false)

    [first, second, third] = healthy
    run!(Revise, w, "pedro", %{id: first, procedure: "Read the second total."})

    # everything verified long ago is stale but what is verified now; one is broken
    Clock.advance_days(w.env, w.d.config.pointer_freshness_days + 1)
    run!(Verify, w, "marta", %{id: second, outcome: :ok})
    run!(Verify, w, "marta", %{id: third, outcome: :broken, reason: "The sheet moved."})
    run!(Revise, w, "pedro", %{id: third, procedure: "Read the last total."})

    Map.merge(w, %{erp: erp, p: healthy})
  end

  defp proposals(w) do
    [_, beds, disputed, below | _] = w.c["projects"]
    [b1, b2 | _] = w.c["building-solutions"]
    [_, r2 | _] = w.c["regulations"]

    for n <- 1..3 do
      propose!(w, "pedro",
        area: "building-solutions",
        text: "The anchor #{n} of the cladding takes a washer."
      )
    end

    propose!(
      w,
      "pedro",
      [area: "building-solutions", text: "The cladding joints stay open."],
      %{pending_links: [%{to: b1, type: :depends_on, reason: "Same system."}, b2, disputed]}
    )

    imports(w, b1)

    propose!(w, "pedro",
      area: "building-solutions",
      type: :change,
      about: b1,
      text: "The crane wall of building-solutions is 9 metres high."
    )

    propose!(w, "pedro",
      area: "regulations",
      type: :change,
      about: r2,
      text: "The scaffold wall of regulations is 4 metres high."
    )

    propose!(w, "pedro", area: "regulations", text: "A norm on the parapet of the roof.")

    propose!(w, "pedro",
      area: "projects",
      type: :change,
      about: beds,
      text: "The scaffold wall of projects is 12 metres high."
    )

    run!(MoveClaim, w, "marta", %{id: below, area: "building-solutions", reason: "Better there."})
    run!(MoveClaim, w, "ana", %{id: b2, area: "regulations", reason: "It is a norm."})

    gap =
      run!(ReportGap, w, "marta", %{
        question: "Who signs the annex of the roof?",
        suggested_area: "projects",
        context: "Asked on site.",
        may_know: ["pedro"]
      })

    propose!(w, "pedro",
      area: "building-solutions",
      text: "The site manager signs the annex of the roof.",
      resolves_gap: gap.gap_id
    )

    for {question, area} <- [
          {"The crane wall of projects is how many metres high?", "projects"},
          {"What margin has the secret price?", "secret"},
          {"Which colour is the gutter of the norms?", "regulations"},
          {"Who pays the harbour levy?", nil}
        ] do
      run!(ReportGap, w, "marta", %{question: question, suggested_area: area})
    end

    for {area, requester, reason} <- [
          {"secret", "pedro", "I price the walls."},
          {"projects", "eva", "Audit of the projects."},
          {"building-solutions", "marta", "A visit."}
        ] do
      request = %AccessRequest{
        id: "areq_" <> area,
        area: area,
        requester: requester,
        reason: reason,
        level: :read,
        created_at: w.d.clock.now(w.d.scope)
      }

      :ok = w.d.uow.in_area(w.d.scope, area, &w.d.access_requests.save_request(&1, request))
    end

    w
  end

  # two imports with a suggested link between their proposals and to one of the network, one closing a gap
  defp imports(w, about) do
    gap =
      run!(ReportGap, w, "marta", %{
        question: "Which washer does the anchor take?",
        suggested_area: "building-solutions"
      })

    for {job, risk} <- [{"import_a", 2}, {"import_b", 7}] do
      location = "drive://#{job}.pdf"

      links = [
        %{from: "c2", to: "c1", type: :depends_on, confidence: 0.8, reason: "It builds on it."},
        %{from: "c2", to: "c9", type: :uses, confidence: 0.2, reason: "Nothing there."}
      ]

      record = %ImportJob{id: job, area: "building-solutions", location: location, links: links}
      :ok = w.d.uow.in_area(w.d.scope, "building-solutions", &w.d.imports.save(&1, record))

      for {ref, batch} <- [{"c1", 1}, {"c2", 2}] do
        import = %{job: job, ref: ref, risk: risk, batch: batch, questions: ["What is #{ref}?"]}
        propose_imported!(w, location, import, gap.gap_id, about)
      end
    end
  end

  defp propose_imported!(w, location, %{ref: ref} = import, gap_id, about) do
    fields = [
      area: "building-solutions",
      text: imported(import.job, ref),
      source: %{location: location, excerpt: "Part #{ref}."}
    ]

    import = if ref == "c1", do: Map.put(import, :gap, gap_id), else: import
    links = if ref == "c2", do: [%{to: about, type: :uses}], else: []
    propose!(w, "pedro", fields, %{import: import, pending_links: links})
  end

  defp imported("import_a", "c1"), do: "Galvanised brackets hold every balcony rail."
  defp imported("import_a", "c2"), do: "Stainless screws fix the timber decking outdoors."
  defp imported("import_b", "c1"), do: "Lime plaster breathes on old stone facades."
  defp imported("import_b", "c2"), do: "Copper flashing seals chimneys against driving rain."

  # searches that answer and that fail, so that there is usage, and the phrasings `explore answerable` tries
  # one in three has no phrasing: the language model is asked. And one in four a phrasing that does not find
  # its claim
  defp phrase!(_w, _area, _id, i) when rem(i, 3) == 2, do: :ok

  defp phrase!(w, area, id, i) do
    claim = w.d.claims.get(w.d.scope, id)
    question = if rem(i, 4) == 3, do: "Zeppelins above #{area}?", else: claim.text
    :ok = w.d.questions.save(w.d.scope, id, claim.version, [question])
  end

  defp questions(w) do
    for {area, ids} <- w.c, {id, i} <- Enum.with_index(ids), do: phrase!(w, area, id, i)

    for actor <- ["marta", "pedro", "ana"], question <- searched(actor) do
      {:ok, _} = Search.run(w.d, actor, %{question: question})
    end

    w
  end

  defp searched(actor) do
    [
      "The crane wall of projects is 2 metres high.",
      "The mortar wall of secret is 4 metres high.",
      "Zeppelins fly above the bakery?",
      "Zeppelins fly above the bakery?",
      "Which wall of #{actor} is the highest?",
      "Gargoyles spit water on the plinth?"
    ]
  end

  defp around(w) do
    [_, beds, disputed | _] = w.c["projects"]
    [b1 | _] = w.c["building-solutions"]
    [s1 | _] = w.c["secret"]

    for {area, claim} <- [{"projects", beds}, {"secret", s1}, {"building-solutions", b1}] do
      run!(CreateWork, w, "marta", %{
        area: area,
        title: "Review the walls of #{area}",
        assignees: ["marta", "pedro"],
        links: [%{type: :claim, id: claim}]
      })
    end

    # past the life of what has one: expired and about to expire
    Clock.advance_days(w.env, 100)

    for {claim, from, to} <- [
          {beds, "pedro", "marta"},
          {disputed, "pedro", "marta"},
          {b1, "pedro", "ana"}
        ] do
      run!(
        Send,
        w,
        from,
        %{to: to, claim_id: claim, text: "Look at this."},
        %{key: "muse", key_id: "k-muse"}
      )
    end

    w
  end

  # the searches of the last days, the only ones `explore` reads: those of `questions/1` are older than its
  # window once the clock has moved. Each reader repeats what found nothing (with and without asking for areas)
  # and what came close, and asks what a claim answers; only some see the claims of `secret`.
  defp asked_lately(w) do
    for actor <- @readers, {question, areas} <- lately(actor), _twice <- 1..2 do
      cmd = %{question: question}
      cmd = if areas, do: Map.put(cmd, :areas, areas), else: cmd
      {:ok, _} = Search.run(w.d, actor, cmd)
    end

    # asked by two different members, once each
    for actor <- ["marta", "pedro"] do
      {:ok, _} = Search.run(w.d, actor, %{question: "Do seagulls nest on the gutter?"})
    end

    w
  end

  defp lately(actor) do
    [
      {"Do penguins migrate through the lobby of #{actor}?", nil},
      {"Which violin concerto plays in the basement of #{actor}?", ["projects"]},
      {"crane wall paint colour chosen by #{actor}", nil},
      {"mortar wall supplier invoice kept by #{actor}", ["building-solutions"]},
      {"crane wall paint colour shade picked today by #{actor}", nil},
      {"The lintel wall of regulations is 6 metres high.", nil},
      {"The plinth wall of building-solutions is 7 metres high.", ["building-solutions"]}
    ] ++ secret_questions(actor)
  end

  defp secret_questions(actor) when actor in ["marta", "luis"],
    do: [{"The scaffold wall of secret is 3 metres high.", nil}]

  defp secret_questions(_actor), do: []

  # ── what is answered ───────────────────────────────────────────────────────────────────────

  @doc "Everything each reader is answered, as text."
  def answers(w) do
    read =
      for actor <- @readers, {name, answer} <- calls(w, actor), into: "" do
        said(actor, name, answer)
      end

    read <> pending(w)
  end

  defp said(actor, name, answer),
    do: "## #{actor} #{name}\n#{BatchedReadsWorld.render(answer)}\n\n"

  defp explore(w, actor, cmd), do: Explore.run(w.d, actor, cmd)
  defp list_pending(w, actor, cmd), do: ListPending.run(w.d, actor, cmd)

  # every page of `call`, following its cursor
  defp pages(call, cmd, pages \\ 6) do
    case call.(cmd) do
      {:ok, %{next_cursor: cursor} = r} when is_binary(cursor) and pages > 1 ->
        [r | pages(call, Map.put(cmd, :cursor, cursor), pages - 1)]

      {:ok, r} ->
        [r]

      other ->
        [other]
    end
  end

  @lists ~w(proposals disputes gaps predicted skill_versions pointers pointer_revisions access)a

  defp calls(w, actor) do
    review = fn extra -> explore(w, actor, Map.merge(%{mode: :to_review}, extra)) end

    queue = [
      {"review queue", review.(%{limit: 100})},
      {"review queue of two", review.(%{limit: 2})},
      {"review queue of projects", review.(%{limit: 100, areas: ["projects"]})}
    ]

    lists =
      for list <- @lists do
        {:ok, %{review: first}} = review.(%{limit: 1, list: list})

        next =
          case first[:next_cursor] do
            %{^list => cursor} -> review.(%{limit: 1, list: list, cursor: cursor})
            _ -> nil
          end

        {"review #{list}", {first, next}}
      end

    listed =
      for {name, cmd} <- [
            {"all", %{}},
            {"by two", %{limit: 2}},
            {"by deadline", %{sort: :deadline}},
            {"by age", %{sort: :age}},
            {"proposals", %{kind: :proposals}},
            {"disputes", %{kind: :disputes}},
            {"gaps", %{kind: :gaps}},
            {"expiry", %{kind: :expiry}},
            {"of projects", %{area: "projects"}},
            {"of agents", %{origin: :agent}},
            {"waiting", %{window: :waiting_7d}},
            {"due", %{window: :in_7d}},
            {"words", %{text: "wall metres", names: %{"pedro" => "Pedro Gil"}}},
            {"count", %{count_only: true}}
          ] do
        {"list_pending #{name}", pages(&list_pending(w, actor, &1), cmd)}
      end

    skills =
      [
        {"skill list", pages(&List.run(w.d, actor, &1), %{})},
        {"skill list by two", pages(&List.run(w.d, actor, &1), %{limit: 2})},
        {"skill list of projects", List.run(w.d, actor, %{area: "projects"})},
        {"skill list archived", List.run(w.d, actor, %{archived: true})},
        {"skill panel", Panel.run(w.d, actor)}
      ]

    explored = [
      {"explore answerable", explore(w, actor, %{mode: :answerable, limit: 20})},
      {"explore answerable of two", explore(w, actor, %{mode: :answerable, limit: 2})},
      {"explore popular", explore(w, actor, %{mode: :popular, limit: 20})},
      {"explore weak", explore(w, actor, %{mode: :weak, limit: 20})},
      {"explore likely_gaps", explore(w, actor, %{mode: :likely_gaps, limit: 20})},
      {"explore for_me",
       explore(w, actor, %{mode: :for_me, limit: 20, context: "walls of the roof"})},
      {"explore for_me of three", explore(w, actor, %{mode: :for_me, limit: 3})},
      {"review queue after the predictions", review.(%{limit: 100})}
    ]

    queue ++ lists ++ listed ++ skills ++ explored
  end

  # `pending` read straight, then from its tray, then from the tray after a change
  defp pending(w) do
    keys = for actor <- @readers, do: {actor, %{key: "k-#{actor}", key_id: "k-#{actor}"}}

    keys =
      keys ++
        [
          {"ana", %{key: "claude", key_id: "k-claude"}},
          {"marta", %{key: "muse", key_id: "k-muse"}}
        ]

    read = fn label ->
      for {actor, key} <- keys, into: "" do
        opts = Map.merge(key, %{permissions: @permissions, views: true})

        said(actor, "pending #{key.key_id} #{label}", pages_of(w, actor, opts)) <>
          said(
            actor,
            "pending summary #{key.key_id} #{label}",
            Pending.run(w.d, actor, %{summary: true}, opts)
          )
      end
    end

    direct = read.("straight")
    apply!(w)
    tray = read.("from its tray")

    propose!(w, "pedro", area: "building-solutions", text: "Visitors sign the book at the desk.")
    [_, _, _, _, old | _] = w.c["projects"]
    dispute!(w, "marta", old, :doubtful, "Once more.")
    apply!(w)

    direct <> tray <> read.("after a change")
  end

  defp pages_of(w, actor, opts),
    do: pages(&Pending.run(w.d, actor, &1, opts), %{limit: 7}, 12)

  defp apply!(w) do
    {:ok, %{failed: []}} = ApplyChanges.run(w.d)
  end
end
