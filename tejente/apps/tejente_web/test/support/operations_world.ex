defmodule TejenteWeb.Test.OperationsWorld do
  @moduledoc """
  The networks the operations of `TejenteWeb.Test.Operations` run in (SPRINT-155): `n` areas and `n` of
  everything the operations list, one in each area. Made through the MCP tools, in the calling process; every
  network is its own.
  """
  import TejenteWeb.Test.McpHelpers,
    only: [create_network: 2, member: 6, member_permissions: 1, unique: 1]

  alias Tejente.Knowledge.Documents.Application.IndexFragments
  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Shared.Infrastructure.EctoNetworkStatus
  alias TejenteWeb.Composition
  alias TejenteWeb.Test.Operations

  # one word apart: no two claims are taken for the same
  @words ~w(crane scaffold mortar gutter lintel plinth joist rafter truss screed flashing parapet)

  @question "When does the wholesale settlement of each supplier close monthly at Ledger?"
  # no claim answers it; the pages of the documents do
  @evidence_question "harbour levy quorum meeting minutes"

  @doc "A network with `n` of each thing and the context of its operations (`n` is at most 12)."
  def build(n) when n in 1..12 do
    areas = for i <- 1..n, do: area(i)
    network = create_network(unique("ops#{n}"), areas)
    :ok = EctoNetworkStatus.record(Scope.new(network), :active)

    boss =
      member(network, "boss", :person, ["role:boss"], member_permissions(true), true)

    asker = member(network, "asker", :agent, [], member_permissions(false), false)

    w = %{
      network: network,
      boss: Operations.connect(network, boss),
      asker: Operations.connect(network, asker)
    }

    # the entity the question names, linked to every claim
    declare_type(w, 1)
    ledger = entity(w, 1, "Ledger")

    items = Enum.reduce(1..n, [], fn i, done -> done ++ [fill(w, i, ledger, done)] end)

    # failed questions, each asked twice: what `explore likely_gaps` and `popular` group
    for i <- 1..n, _ <- 1..2 do
      ok(w.asker, :search, %{"question" => "Zeppelins fly above the #{word(i)} bakery?"})
    end

    %{
      session: w.boss,
      question: @question,
      evidence_question: @evidence_question,
      claim_id: hd(items).claim,
      change: fn -> change(w.asker) end
    }
  end

  defp area(i),
    do: %{
      "id" => "area-#{i}",
      "owner" => "role:boss",
      "policy" => %{"level" => "reviewed", "defaultVisibility" => "public"}
    }

  # one more proposal waiting for `boss`
  defp change(asker) do
    ok(asker, :propose, %{
      "requestId" => rid(),
      "type" => "new",
      "area" => "area-1",
      "text" => "Visitors sign the #{unique("book")} at the front desk before entering.",
      "source" => source(1)
    })
  end

  defp word(i), do: Enum.at(@words, i - 1)
  defp rid, do: unique("req")
  defp source(i), do: %{"location" => "drive://area-#{i}", "excerpt" => "page #{i}"}

  defp ok(session, tool, args), do: Operations.call!(session, tool, args)

  # the areas are reviewed, so that what the asker proposes waits: the owner approves what it publishes
  defp publish(w, i, text) do
    id =
      ok(w.boss, :propose, %{
        "requestId" => rid(),
        "type" => "new",
        "area" => "area-#{i}",
        "text" => text,
        "source" => source(i)
      })["claimId"]

    ok(w.boss, :decide, %{"requestId" => rid(), "ids" => [id], "action" => "approve"})
    id
  end

  defp link(w, from, to),
    do:
      ok(w.boss, :link, %{
        "requestId" => rid(),
        "from" => from,
        "to" => to,
        "type" => "depends_on"
      })

  defp declare_type(w, i),
    do:
      ok(w.boss, :entity, %{
        "action" => "types",
        "op" => "declare",
        "requestId" => rid(),
        "area" => "area-#{i}",
        "name" => "system#{i}",
        "kind" => "generic"
      })

  defp entity(w, i, name),
    do:
      ok(w.boss, :entity, %{
        "action" => "create",
        "requestId" => rid(),
        "area" => "area-#{i}",
        "type" => "system#{i}",
        "name" => name,
        "responsible" => "boss"
      })["entityId"]

  defp entity_link(w, entity, target),
    do:
      ok(w.boss, :entity, %{
        "action" => "link",
        "requestId" => rid(),
        "id" => entity,
        "target" => target
      })

  defp fill(w, i, ledger, done) do
    word = word(i)
    area = "area-#{i}"
    boss = fn tool, args -> ok(w.boss, tool, args) end

    # one active claim, one in dispute and one suspect because it depends on the disputed one
    claim =
      publish(w, i, "The wholesale settlement of the #{word} supplier closes monthly at Ledger.")

    disputed =
      publish(w, i, "The #{word} wholesale settlement is paid in cash on delivery at Ledger.")

    suspect =
      publish(w, i, "The #{word} discount applies to the monthly wholesale settlement at Ledger.")

    link(w, suspect, disputed)

    # the phrasing a language model would have written, so that `explore answerable` has what to offer
    cache_question(w, claim, "When does the #{word} supplier settlement close?")

    ok(w.asker, :dispute, %{
      "requestId" => rid(),
      "id" => disputed,
      "type" => "doubtful",
      "reason" => "The #{word} figures look old."
    })

    hub = if done == [], do: claim, else: hd(done).claim
    if done != [], do: link(w, claim, hub)

    if i > 1, do: declare_type(w, i)
    desk = entity(w, i, "Desk #{word}")
    entity_link(w, ledger, claim)
    entity_link(w, desk, claim)

    pointer =
      boss.(:pointer, %{
        "action" => "create",
        "requestId" => rid(),
        "area" => area,
        "name" => "#{word} balance",
        "description" => "Where the #{word} balance lives.",
        "destination" => desk,
        "procedure" => "Open the #{word} sheet and read the total."
      })["pointerId"]

    boss.(:decide, %{"requestId" => rid(), "ids" => [pointer], "action" => "approve"})

    for target <- Enum.uniq([claim, hub]) do
      boss.(:pointer, %{
        "action" => "link",
        "requestId" => rid(),
        "id" => pointer,
        "target" => target,
        "useNote" => "Check the #{word} balance."
      })
    end

    # a change to the pointer that waits for the owner
    boss.(:pointer, %{
      "action" => "revise",
      "requestId" => rid(),
      "id" => pointer,
      "procedure" => "Open the #{word} sheet and read the last total."
    })

    boss.(:work, %{
      "action" => "create",
      "requestId" => rid(),
      "area" => area,
      "title" => "Review the #{word} settlement",
      "assignees" => ["boss"],
      "links" => [%{"type" => "claim", "id" => claim}]
    })

    ok(w.asker, :report_gap, %{
      "requestId" => rid(),
      "question" => "Who signs the #{word} annex?",
      "suggestedArea" => area
    })

    ok(w.asker, :propose, %{
      "requestId" => rid(),
      "type" => "change",
      "about" => claim,
      "area" => area,
      "text" => "The wholesale settlement of the #{word} supplier closes weekly at Ledger.",
      "source" => source(i)
    })

    document(w, i, hub)

    boss.(:custody, %{
      "action" => "deposit",
      "requestId" => rid(),
      "area" => area,
      "title" => "#{word} board",
      "description" => "#{word} tracker",
      "url" => "https://example.com/#{word}"
    })

    skill(w, i)

    ok(w.asker, :handoff, %{
      "action" => "send",
      "requestId" => rid(),
      "to" => "boss",
      "text" => "Look at #{word}.",
      "claimId" => claim
    })

    workflow(w, i)

    %{claim: claim}
  end

  defp deps(w) do
    {:ok, config, _} = Composition.load_config(w.network)
    Composition.deps(w.network, config)
  end

  defp cache_question(w, claim, question) do
    d = deps(w)
    :ok = d.questions.save(d.scope, claim, d.claims.get(d.scope, claim).version, [question])
  end

  # a document with its page as evidence of the claim the others hang from
  defp document(w, i, claim) do
    text = "#{word(i)} harbour levy quorum meeting minutes."

    id =
      ok(w.boss, :custody, %{
        "action" => "deposit",
        "requestId" => rid(),
        "area" => "area-#{i}",
        "title" => "#{word(i)} minutes",
        "name" => "minutes-#{i}.md",
        "text" => text
      })["documentId"]

    d = deps(w)
    {:ok, _} = IndexFragments.run(d, %{document_id: id}, 1, [%{text: text}])
    [fragment] = d.fragments.list_document(d.scope, id)

    :ok =
      d.uow.in_area(d.scope, "area-#{i}", fn tx ->
        d.fragments.link(tx, claim, fragment.id, text)
      end)
  end

  # one version offered and another waiting for approval
  defp skill(w, i) do
    name = "#{word(i)}-close"

    version = fn number ->
      ok(w.boss, :skill, %{
        "action" => "publish",
        "requestId" => rid(),
        "area" => "area-#{i}",
        "name" => name,
        "version" => number,
        "text" => "---\nname: #{name}\ndescription: #{word(i)}\n---\nSteps #{number}.",
        "confirm" => true
      })["versionId"]
    end

    first = version.("1.0.0")
    ok(w.boss, :decide, %{"requestId" => rid(), "ids" => [first], "action" => "approve"})
    version.("1.1.0")
  end

  defp workflow(w, i) do
    version =
      ok(w.boss, :workflow, %{
        "action" => "create",
        "requestId" => rid(),
        "area" => "area-#{i}",
        "name" => "#{word(i)} proposals",
        "phases" => [
          %{
            "name" => "#{word(i)} draft",
            "responsible" => %{"person" => "boss"},
            "closes" => "The draft.",
            "workTitle" => "Draft the #{word(i)} offer"
          }
        ]
      })["versionId"]

    ok(w.boss, :decide, %{"requestId" => rid(), "ids" => [version], "action" => "approve"})

    ok(w.boss, :workflow, %{
      "action" => "case-start",
      "requestId" => rid(),
      "area" => "area-#{i}",
      "name" => "#{word(i)} client"
    })
  end
end
