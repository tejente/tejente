defmodule Tejente.Knowledge.Test.ListsWorld do
  @moduledoc """
  The world whose lists are saved (SPRINT-163): documents, works, cases and pointers of every kind of
  visibility, state and date, in areas each member reads differently, with links and dependencies to things
  some of them do not see. `answers/2` walks filters, orders and cursors for several members and renders
  pages, totals, cursors and items. The attributes of each thing come from a stable hash of its number.
  """
  alias Tejente.Knowledge.Cases.Application.Search, as: CaseSearch
  alias Tejente.Knowledge.Cases.Domain.Case
  alias Tejente.Knowledge.Documents.Application.{ListDocuments, PendingDocuments}
  alias Tejente.Knowledge.ExternalSystems.Domain.{Endpoint, ExternalSystem}
  alias Tejente.Knowledge.Pointers.Application.Search, as: PointerSearch
  alias Tejente.Knowledge.Pointers.Domain.Pointer
  alias Tejente.Knowledge.Search.Application.Search
  alias Tejente.Knowledge.Shared.Application.{AreaUsage, Context}
  alias Tejente.Knowledge.Shared.Domain.NotLoaded
  alias Tejente.Knowledge.Test.ClaimListWorld
  alias Tejente.Knowledge.Test.Contracts.Helpers
  alias Tejente.Knowledge.Test.InMemory.Env
  alias Tejente.Knowledge.Work.Application.Search, as: WorkSearch
  alias Tejente.Knowledge.Workflows.Domain.{Phase, WorkflowVersion}

  @now ~U[2026-12-10 10:00:00.000000Z]
  @day 86_400
  @members ~w(marta pedro ana luis agent:prices eva)
  @areas ~w(open open pub restricted tech sub)
  @web %{key: "web"}
  @laptop %{key: "laptop", key_id: "k1"}
  @questions [
    "Revisar acta de la fachada",
    "Petición de obra del año",
    "Price list of the supplier contract",
    "Nothing matches xylophone",
    # no word long enough to be compared: only what is linked to the claims found
    "del año"
  ]

  def members, do: @members
  def now, do: @now
  def areas, do: ClaimListWorld.areas()
  def actors, do: ClaimListWorld.actors()

  @doc "Sets the world's access and writes everything through the stores of `w`."
  def build(w) do
    access = ClaimListWorld.access()
    Env.update(w.env, &put_in(&1, [:networks, w.d.scope.network_id, :access], access))

    vectors = Context.embed!(w.d, Enum.map(claims(), & &1.text), :document)

    Helpers.write(%{d: w.d}, fn tx ->
      Enum.each(claims(), &(:ok = w.d.claims.save(tx, &1)))

      claims()
      |> Enum.zip(vectors)
      |> Enum.each(fn {claim, vector} -> :ok = Context.index_claim(w.d, tx, claim, vector) end)

      Enum.each(gaps(), &(:ok = w.d.gaps.save(tx, &1)))
      Enum.each(disputes(), &(:ok = w.d.disputes.save(tx, &1)))
      Enum.each(documents(), &(:ok = w.d.documents.save(tx, &1)))
      Enum.each(entities(), &(:ok = w.d.entities.save(tx, &1)))
      Enum.each(pointers(), &(:ok = w.d.pointers.save(tx, &1)))
      :ok = w.d.external_systems.insert(tx, system("extsys_1", "Cost system"))
      Enum.each(versions(), &(:ok = w.d.workflows.save_version(tx, &1)))
      Enum.each(cases(), &(:ok = w.d.cases.save(tx, &1)))
      Enum.each(works(), &(:ok = w.d.work.save(tx, &1)))
      Enum.each(dependencies(), &(:ok = w.d.dependencies.save(tx, &1)))
    end)

    w
  end

  # ── what is in it ─────────────────────────────────────────────────────────────────────────

  defp pick(n, key, values), do: Enum.at(values, :erlang.phash2({n, key}, length(values)))
  defp ago(days), do: DateTime.add(@now, -days * @day, :second)
  defp ahead(days), do: DateTime.add(@now, days * @day, :second)
  defp micro(at, n), do: DateTime.add(at, n, :microsecond)
  defp two(n), do: String.pad_leading(Integer.to_string(n), 2, "0")

  defp claims do
    for n <- 1..20 do
      Helpers.claim("claim_#{two(n)}",
        text:
          pick(n, :text, ["La fachada", "Petición de obra", "Price list", "Acta del año"]) <>
            " #{n}",
        area: pick(n, :claim_area, @areas),
        visibility: pick(n, :claim_visibility, ["public", "internal", "role:partner"])
      )
    end
  end

  defp gaps do
    for n <- 1..20 do
      Helpers.gap("gap_#{two(n)}",
        area: pick(n, :gap_area, [nil | @areas]),
        state: pick(n, :gap_state, [:open, :predicted, :proposed, :resolved, :discarded])
      )
    end
  end

  defp disputes do
    for n <- 1..12 do
      Helpers.dispute("dispute_#{two(n)}",
        claim: "claim_#{two(pick(n, :disputed, Enum.to_list(1..24)))}",
        open: pick(n, :open, [true, true, false])
      )
    end
  end

  def documents do
    for n <- 1..60, do: document(n)
  end

  defp document(n) do
    depositor = pick(n, :depositor, ~w(marta pedro ana agent:prices))

    Helpers.document("doc_#{two(n)}",
      area: pick(n, :area, @areas),
      title: pick(n, :title, ["Acta de obra", "Petición", "Contract", "ano", "Año fiscal"]),
      description: pick(n, :description, [nil, "Lana de roca", "About the façade", "petición"]),
      tags: pick(n, :tags, [[], ["obra"], ["prueba", "obra"], ["Petición"]]),
      depositor: depositor,
      status: pick(n, :status, [:active, :active, :active, :active, :retired]),
      restricted: pick(n, :restricted, [false, true]),
      share_with: shares(n),
      retain_until: pick(n, :retain, [nil, ago(3), ahead(20), ahead(20), ahead(400)]),
      versions: document_versions(n, depositor),
      downloads: downloads(n)
    )
  end

  defp shares(n) do
    for k <- 1..pick(n, :shares, [1, 1, 2, 3]),
        to =
          pick({n, k}, :to, ~w(pedro ana luis eva agent:prices role:partner role:site-manager)),
        uniq: true do
      %{
        to: to,
        until:
          pick({n, k}, :until, [
            nil,
            nil,
            ago(1),
            micro(@now, -1),
            @now,
            micro(@now, 1),
            ahead(5)
          ]),
        outside?: pick({n, k}, :outside, [false, true])
      }
    end
  end

  defp document_versions(n, depositor) do
    for k <- 1..pick(n, :versions, [1, 1, 2]) do
      key = pick({n, k}, :key, ["web", "laptop"])

      version = %{
        number: k,
        sha256: "sha#{n}-#{k}",
        size: n,
        media_type: pick({n, k}, :type, ["application/pdf", "text/plain", "image/png"]),
        name: pick({n, k}, :name, ["acta.pdf", "petición.txt", "plan-obra.png", "notes"]),
        vault_ref: "vault/#{n}/#{k}",
        by: pick({n, k}, :by, [depositor, "pedro", "luis", "ana"]),
        key: key,
        at: pick({n, k}, :at, [ago(30), ago(10), ago(10), ago(2), micro(ago(2), 7)]),
        link: false
      }

      if key == "laptop" and pick({n, k}, :kid, [true, false]),
        do: Map.put(version, :key_id, "k1"),
        else: version
    end
  end

  defp downloads(n) do
    for k <- 1..pick(n, :downloads, [1, 2, 4]),
        pick({n, k}, :downloaded, [true, false]) do
      download = %{
        actor: pick({n, k}, :actor, ~w(marta pedro ana luis eva agent:prices)),
        version: pick({n, k}, :version, [1, 2]),
        key: pick({n, k}, :download_key, ["web", "laptop"]),
        at: ago(1)
      }

      if pick({n, k}, :with_id, [true, false]),
        do: Map.put(download, :key_id, pick({n, k}, :download_id, ["web", "k1"])),
        else: download
    end
  end

  defp entities do
    for n <- 1..10 do
      struct!(Tejente.Knowledge.Entities.Domain.Entity,
        id: "entity_#{two(n)}",
        area: pick(n, :entity_area, @areas),
        type: "system",
        kind: :system,
        name: "System #{n}",
        author: "marta",
        created_at: ago(50),
        updated_at: ago(50)
      )
    end
  end

  defp pointers do
    for n <- 1..45 do
      %Pointer{
        id: "pointer_#{two(n)}",
        area: pick(n, :area, @areas),
        name:
          pick(n, :name, ["Precios", "precios", "Acústica zona B", "Año fiscal", "Ano"]) <>
            " #{rem(n, 7)}",
        description: pick(n, :description, ["Where the prices live", "Petición de obra", "ERP"]),
        destination:
          pick(n, :destination, for(k <- 1..10, do: "entity_#{two(k)}") ++ ["entity_99"]),
        proposer: pick(n, :proposer, ~w(marta pedro ana)),
        created_at: ago(90),
        updated_at: ago(90),
        decided_at: pick(n, :decided, [ago(80), ago(5)]),
        decided_by: "marta",
        state: pick(n, :state, [:active, :active, :active, :proposed, :rejected, :retired]),
        health: pick(n, :health, [nil, :ok, :broken, :stale]),
        last_verified_at: pick(n, :verified, [nil, ago(1), ago(400)]),
        broken_reason: "moved",
        history: []
      }
    end
  end

  defp system(id, name) do
    %ExternalSystem{
      id: id,
      name: name,
      created_by: "marta",
      created_at: ago(100),
      confirmed: %Endpoint{url: "https://example.test/#{id}", secret: "s", areas: :all}
    }
  end

  defp phases do
    [
      %Phase{name: "Review", responsible: %{person: "pedro"}, closes: "c", work_title: "Review"},
      %Phase{
        name: "Sign",
        responsible: %{person: "marta"},
        closes: "c",
        work_title: "Sign",
        blocked_handoff: %{role: "role:partner"}
      }
    ]
  end

  defp versions do
    for area <- Enum.uniq(@areas), number <- 1..pick(area, :numbers, [1, 2]) do
      %WorkflowVersion{
        id: "version_#{area}_#{number}",
        workflow_id: "workflow_#{area}",
        area: area,
        number: number,
        name: "Flow #{area}",
        phases: phases(),
        author: "marta",
        created_at: ago(100),
        state: :approved
      }
    end
  end

  defp cases do
    for n <- 1..36 do
      area = pick(n, :area, @areas)
      phase = pick(n, :phase, ["Review", "Sign"])

      %Case{
        id: "case_#{two(n)}",
        area: area,
        workflow_id: pick(n, :workflow, ["workflow_#{area}", "workflow_other"]),
        version_id: "version_#{area}_1",
        version: 1,
        name: pick(n, :name, ["Licence", "LICENCE bis", "Obra Ñ", "petición"]) <> " #{n}",
        author: "marta",
        created_at: pick(n, :created, [ago(9), ago(9), ago(8), micro(ago(8), 3), ago(1)]),
        updated_at: ago(1),
        state: pick(n, :state, [:open, :open, :open, :done, :cancelled]),
        ended_at: pick(n, :ended, [nil, ago(1)]),
        phase: phase,
        stalled:
          pick(n, :stalled, [nil, nil, nil, %{phase: phase, reason: "nobody", at: ago(1)}]),
        steps:
          pick(n, :steps, [
            [],
            [
              %{
                phase: phase,
                visit: 1,
                work_id: "work_#{two(n)}",
                opened_at: ago(5),
                closed_at: nil,
                closed_by: nil,
                outcome: nil,
                branch: nil,
                approved_by: nil,
                approved_at: nil
              }
            ]
          ]),
        attachments: [],
        history: []
      }
    end
  end

  def works do
    for n <- 1..70, do: work(n)
  end

  defp work(n) do
    system = pick(n, :system, [nil, nil, nil, nil, "extsys_1", "extsys_9"])

    Helpers.work("work_#{two(n)}",
      area: pick(n, :area, @areas),
      title:
        pick(n, :title, ["Revisar acta", "Petición de obra", "Price list", "Año", "ano"]) <>
          " #{n}",
      description: pick(n, :description, [nil, "La fachada", "Contract of the supplier"]),
      state: pick(n, :state, [:open, :open, :in_progress, :blocked, :done, :obsolete]),
      priority: pick(n, :priority, [:low, :normal, :high, :urgent]),
      due_at: pick(n, :due, [nil, ago(3), ago(3), @now, ahead(3), micro(ahead(3), 1)]),
      author: pick(n, :author, ~w(marta pedro ana)),
      created_at: pick(n, :created, [ago(6), ago(6), ago(4), micro(ago(4), 2), ago(1)]),
      updated_at: ago(1),
      assignees: if(system, do: [], else: assignees(n)),
      system: system,
      links: links(n),
      claim: lease(n),
      case_id: pick(n, :case, [nil, "case_#{two(n)}"]),
      phase: pick(n, :phase, [nil, "Review", "Sign", "Revisión"]),
      late_at: pick(n, :late, [nil, nil, ago(1)]),
      expected_at: pick(n, :expected, [nil, ago(2), ahead(2)]),
      history: []
    )
  end

  defp assignees(n) do
    for id <- pick(n, :assignees, [[], ["pedro"], ["pedro", "ana"], ["agent:prices"]]),
        do: %{id: id, at: ago(2), by: "marta"}
  end

  defp links(n) do
    for k <- 1..pick(n, :links, [1, 2, 3, 4]), uniq: true do
      {type, prefix, among} =
        pick({n, k}, :link, [
          {:claim, "claim_", 24},
          {:document, "doc_", 64},
          {:gap, "gap_", 24},
          {:work, "work_", 74}
        ])

      %{type: type, id: prefix <> two(pick({n, k}, :target, Enum.to_list(1..among)))}
    end
  end

  defp lease(n) do
    pick(n, :lease, [
      nil,
      nil,
      %{actor_id: "pedro", key: "laptop", key_id: "k1", expires_at: ahead(1), offered: false},
      %{actor_id: "pedro", key: "laptop", key_id: "k1", expires_at: ago(1), offered: false}
    ])
  end

  defp dependencies do
    for n <- 1..70, rem(n, 3) == 0 do
      on = pick(n, :on, Enum.to_list(1..72))

      Helpers.dependency("work_#{two(n)}", "work_#{two(on)}",
        removed_at: pick(n, :removed, [nil, nil, nil, ago(1)])
      )
    end
  end

  # ── the walks ─────────────────────────────────────────────────────────────────────────────

  def document_commands do
    filters = [
      %{},
      %{area: "open"},
      %{area: "tech"},
      %{area: "nope"},
      %{shared_with_me: true},
      %{since: ago(10)},
      %{tag: "obra"},
      %{tag: "Petición"},
      %{keywords: ["peticion"]},
      %{keywords: ["ACTA", "obra"]},
      %{keywords: ["ano"]},
      %{keywords: ["año"]},
      %{keywords: ["roca"]},
      %{keywords: ["roca", "obra"], match: :any, without_description: true},
      %{keywords: ["facade", "plan"], match: :any},
      %{keywords: ["..."]},
      %{unread: true},
      %{by_my_agents: true},
      %{media_type: "application/pdf"},
      %{area: "open", keywords: ["obra"], unread: true}
    ]

    sorted =
      for sort <- [:recent, :title, :retention],
          filter <- [%{}, %{keywords: ["obra"]}, %{unread: true}],
          do: Map.merge(filter, %{sort: sort, with_total: true, with_types: true})

    filters ++ sorted
  end

  # which key asks changes only what counts as not downloaded
  defp keys(cmd), do: if(cmd[:unread], do: [@web, @laptop], else: [@web])

  def work_commands do
    filters = [
      %{},
      %{area: "open"},
      %{areas: ["pub"], area: "sub"},
      %{area: "tech"},
      %{area: "nope"},
      %{states: [:open]},
      %{states: ["blocked", "done"]},
      %{assignee: "me"},
      %{assignee: "ana"},
      %{author: "pedro"},
      %{priority: "high"},
      %{text: "peticion"},
      %{text: "año"},
      %{text: "la FACHADA"},
      %{due_before: "2026-12-10T10:00:00Z"},
      %{waiting: true},
      %{waiting: false},
      %{link: "claim_03"},
      %{link: "doc_53"},
      %{phase: "revision"},
      %{unassigned: true},
      %{with_overdue: true},
      %{area: "open", states: [:open], priority: :normal}
    ]

    filters ++
      for(
        sort <- [:due],
        filter <- [%{}, %{with_overdue: true}, %{waiting: true}, %{text: "obra"}],
        do: Map.put(filter, :sort, sort)
      )
  end

  def case_commands do
    [
      %{},
      %{area: "open"},
      %{area: "tech"},
      %{area: "nope"},
      %{states: [:open]},
      %{states: [:done, :cancelled]},
      %{id: "workflow_open"},
      %{id: "workflow_other"},
      %{text: "licence"},
      %{text: "Ñ"},
      %{text: "petic"},
      %{area: "open", states: [:open], text: "obra"}
    ]
  end

  def pointer_commands do
    [
      %{},
      %{area: "open"},
      %{areas: ["pub"], area: "sub"},
      %{area: "tech"},
      %{area: "nope"},
      %{state: :active},
      %{state: :proposed},
      %{state: :retired},
      %{health: :ok},
      %{health: :broken},
      %{health: :stale},
      %{name: "precios"},
      %{name: "acustica b"},
      %{name: "año"},
      %{text: "peticion obra"},
      %{text: "prices live"},
      %{area: "open", state: :active, health: :ok}
    ]
  end

  @doc "Every list walked for every member, as text."
  def answers(w, :documents),
    do:
      walks(
        for(cmd <- document_commands(), key <- keys(cmd), do: {cmd, key}),
        fn member, {cmd, key}, cursor ->
          ListDocuments.run(w.d, member, Map.merge(%{limit: 9, cursor: cursor}, cmd), key)
        end,
        :documents
      )

  def answers(w, :work),
    do: walks(work_commands(), &WorkSearch.run(w.d, &1, paged(&2, &3)), :works)

  def answers(w, :cases),
    do: walks(case_commands(), &CaseSearch.run(w.d, &1, paged(&2, &3)), :cases)

  def answers(w, :pointers),
    do: walks(pointer_commands(), &PointerSearch.run(w.d, &1, paged(&2, &3)), :pointers)

  # what a question relates to: it records usage and predicted gaps, so it is asked last
  def answers(w, :related) do
    IO.iodata_to_binary(
      for member <- @members, question <- @questions do
        cmd = %{question: question, limit: 10}
        {:ok, result} = Search.run(w.d, member, cmd, %{related: true})
        found = Enum.map(result.results, & &1.id)
        [member, " ", question, " ", say(found), "\n  ", say(result.related), "\n"]
      end
    )
  end

  def answers(w, :counters) do
    pending =
      for member <- @members, key <- [@web, @laptop] do
        [member, " ", key.key, " ", say(PendingDocuments.run(w.d, member, %{}, key)), "\n"]
      end

    usage =
      for area <- Enum.uniq(@areas) ++ ["nope"],
          do: [area, " ", say(AreaUsage.run(w.d, area)), "\n"]

    IO.iodata_to_binary([pending, usage])
  end

  defp paged(cmd, cursor), do: Map.merge(%{limit: 8, cursor: cursor}, cmd)

  # Each page names its items by a digest of what they say; what each one says is written once, at the end.
  defp walks(commands, run, field) do
    {walks, seen} =
      Enum.map_reduce(
        for(member <- @members, cmd <- commands, do: {member, cmd}),
        %{},
        fn {member, cmd}, seen ->
          {pages, seen} = walk(&run.(member, cmd, &1), field, nil, seen)
          {[member, " ", say(cmd), "\n" | pages], seen}
        end
      )

    items = seen |> Enum.sort() |> Enum.map(fn {digest, item} -> [digest, " ", item, "\n"] end)
    IO.iodata_to_binary([walks, "\nitems\n" | items])
  end

  defp walk(run, field, cursor, seen) do
    case run.(cursor) do
      {:error, e} ->
        {["  error #{e.code}\n"], seen}

      {:ok, result} ->
        {items, rest} = Map.pop!(result, field)
        said = Enum.map(items, &say/1)
        digests = Enum.map(said, &digest/1)
        seen = Enum.into(Enum.zip(digests, said), seen)
        page = ["  ", say(rest), " [", Enum.intersperse(digests, " "), "]\n"]

        case rest[:next_cursor] do
          nil ->
            {[page], seen}

          next ->
            {pages, seen} = walk(run, field, next, seen)
            {[page | pages], seen}
        end
    end
  end

  defp digest(text),
    do: :crypto.hash(:sha256, text) |> binary_part(0, 5) |> Base.encode16(case: :lower)

  # a map prints in no promised order
  defp say(value), do: inspect(canonical(value), limit: :infinity, printable_limit: :infinity)

  # a field a light row was not asked for must reach no answer
  defp canonical(%NotLoaded{}), do: raise("an answer holds what was not loaded")
  defp canonical(%DateTime{} = at), do: DateTime.to_unix(at, :microsecond)
  defp canonical({:ok, value}), do: canonical(value)
  defp canonical(%_{} = struct), do: canonical(Map.from_struct(struct))

  defp canonical(map) when is_map(map),
    do: map |> Enum.map(fn {k, v} -> {k, canonical(v)} end) |> Enum.sort()

  defp canonical(list) when is_list(list), do: Enum.map(list, &canonical/1)
  defp canonical(other), do: other
end
