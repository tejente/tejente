defmodule Tejente.Knowledge.ListActivityTest do
  # AC2..AC6 (redesign F5): what the agents of a network did, merged from the question log, the events and
  # the AI log, with the privacy rule decided in the read.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Claims.Application.{Decide, Propose}
  alias Tejente.Knowledge.Disputes.Application.Dispute
  alias Tejente.Knowledge.Documents.Application.Deposit
  alias Tejente.Knowledge.Handoffs.Application.Send
  alias Tejente.Knowledge.History.Application.ListActivity
  alias Tejente.Knowledge.Search.Application.Search
  alias Tejente.Knowledge.Test.InMemory.{AiUsage, Clock}
  alias Tejente.Knowledge.Work.Application.Create

  # ── the world and who acts in it ─────────────────────────────────────────────────────────────

  defp hidden_world do
    areas =
      Enum.map(areas(), fn
        %{id: "projects"} = a -> %{a | policy: %{a.policy | default_visibility: "role:partner"}}
        a -> a
      end)

    Tejente.Knowledge.Test.Fixture.setup(areas: areas)
  end

  defp with_caller(w, caller), do: %{w | d: %{w.d | scope: %{w.d.scope | caller: caller}}}

  defp agent(w, actor, name),
    do: with_caller(w, %{actor: actor, api_key_id: "key_#{name}", api_key_name: name})

  defp person(w, actor), do: with_caller(w, %{actor: actor})

  # One minute passes between two things, so that their order is known.
  defp tick(w, minutes \\ 1), do: Clock.set(w.env, DateTime.add(now(w), minutes * 60))
  defp now(w), do: Clock.now(w.d.scope)

  defp ask(w, actor, question, areas \\ ["projects"]) do
    {:ok, _} = Search.run(w.d, actor, %{question: question, areas: areas})
    tick(w)
  end

  defp propose(w, actor, area, text) do
    {:ok, r} = Propose.run(w.d, actor, cmd(area: area, text: text))
    tick(w)
    r.claim_id
  end

  defp deposit(w, actor, title) do
    cmd = %{request_id: req(), area: "projects", title: title, text: "# #{title}"}
    {:ok, %{document_id: id}} = Deposit.run(w.d, actor, cmd, %{key: "muse"})
    tick(w)
    id
  end

  defp work(w, actor, title) do
    {:ok, %{work_id: id}} =
      Create.run(w.d, actor, %{request_id: req(), area: "projects", title: title})

    tick(w)
    id
  end

  defp activity(w, actor, cmd \\ %{}, opts \\ %{}) do
    {:ok, r} = ListActivity.run(w.d, actor, cmd, opts)
    r
  end

  defp kinds(r), do: Enum.map(r.items, & &1.kind)
  defp verbs(r), do: Enum.map(r.items, & &1.verb)

  # The claim of the scene is seeded as a person's work from a screen, which Actividad leaves out.
  defp base do
    w = setup()

    claim =
      active_claim(person(w, "marta"), area: "projects", text: "Wool is 8 cm thick in zone B.")

    {w, claim}
  end

  # ── AC2 ──────────────────────────────────────────────────────────────────────────────────────

  test "AC2 lists the actions of agents newest first: my agents, or the whole network" do
    {w, _} = base()
    pedro = agent(w, "pedro", "Claude laptop")
    marta = agent(w, "marta", "Informe semanal")

    ask(pedro, "pedro", "Who approves the August holidays?")
    propose(marta, "marta", "building-solutions", "Anchors are stainless steel A4.")
    propose(pedro, "pedro", "projects", "The site opens at 8:00.")

    mine = activity(w, "pedro")
    assert verbs(mine) == [:published, :asked]
    assert Enum.all?(mine.items, &(&1.actor == "pedro" and &1.via == "Claude laptop"))

    network = activity(w, "pedro", %{scope: :network})
    assert verbs(network) == [:published, :proposed, :asked]
    assert network.total == 3

    assert Enum.map(network.items, & &1.via) == [
             "Claude laptop",
             "Informe semanal",
             "Claude laptop"
           ]
  end

  test "AC2 pages of a list neither repeat nor skip, even with new actions between two pages" do
    {w, _} = base()
    a = agent(w, "pedro", "Claude laptop")
    for n <- 1..5, do: ask(a, "pedro", "Question number #{n}?")

    first = activity(w, "pedro", %{limit: 2})
    assert first.total == 5
    assert length(first.items) == 2

    ask(a, "pedro", "A late question?")

    second = activity(w, "pedro", %{limit: 2, cursor: first.next_cursor})
    third = activity(w, "pedro", %{limit: 2, cursor: second.next_cursor})

    ids = Enum.map(first.items ++ second.items ++ third.items, & &1.id)
    assert length(ids) == 5
    assert ids == Enum.uniq(ids)
    assert third.next_cursor == nil
  end

  test "AC2 what a person did from a screen is not an agent's; what has no mark is old and unidentified" do
    {w, _} = base()

    ask(person(w, "pedro"), "pedro", "A question from the screen?")
    ask(w, "pedro", "A question from before the marks?")
    ask(agent(w, "pedro", "Claude laptop"), "pedro", "A question from an agent?")

    r = activity(w, "pedro")
    assert Enum.map(r.items, & &1.via) == ["Claude laptop", nil]
    assert r.unidentified
    assert r.agents == ["Claude laptop"]
  end

  # ── AC3 ──────────────────────────────────────────────────────────────────────────────────────

  test "AC3 filters by kind, result, area, agent and period" do
    {w, claim} = base()
    pedro = agent(w, "pedro", "Claude laptop")
    marta = agent(w, "marta", "Informe semanal")

    ask(pedro, "pedro", "Wool is 8 cm thick in zone B.")
    ask(pedro, "pedro", "Something nobody ever wrote down?")
    propose(marta, "marta", "building-solutions", "Anchors are stainless steel A4.")
    deposit(pedro, "pedro", "Plan de obra")
    work(marta, "marta", "Revisar la fachada")

    {:ok, _} =
      Dispute.run(pedro.d, "pedro", %{
        request_id: req(),
        id: claim,
        type: :doubtful,
        reason: "Old."
      })

    all = fn cmd -> activity(w, "pedro", Map.put(cmd, :scope, :network)) end

    assert all.(%{}).total == 6
    assert kinds(all.(%{kind: :ask})) == [:ask, :ask]
    assert all.(%{kind: :doc}).total == 1
    assert all.(%{kind: :work}).total == 1
    assert all.(%{kind: :dispute}).total == 1
    assert all.(%{kind: :propose}).total == 1

    assert all.(%{result: :gap}).total == 1
    assert all.(%{result: :ok, kind: :ask}).total == 1
    assert all.(%{result: :pending}).total == 2

    assert all.(%{area: "building-solutions"}).total == 1
    assert all.(%{area: "projects"}).total == 5

    assert all.(%{agent: "Informe semanal"}).total == 2
    assert all.(%{agent: "Claude laptop"}).total == 4
    assert all.(%{agent: :unidentified}).total == 0

    tick(w, 8 * 24 * 60)
    assert all.(%{}).total == 0
    assert all.(%{period: 30}).total == 6
    assert all.(%{period: 1}).total == 0
  end

  test "AC3 keywords look at the agent, the owner's name and the text, ignoring case and accents" do
    {w, _} = base()
    pedro = agent(w, "pedro", "Claude portátil")
    marta = agent(w, "marta", "Informe semanal")

    ask(pedro, "pedro", "How thick is the wool in zone B?")
    deposit(marta, "marta", "Política de gastos")

    names = %{"pedro" => "Pedro Ruiz", "marta" => "Marta Gil"}

    search = fn words ->
      activity(w, "pedro", %{scope: :network, keywords: words, names: names})
    end

    assert search.(["PORTATIL"]).total == 1
    assert search.(["gil"]).total == 1
    assert search.(["politica"]).total == 1
    assert search.(["thick", "wool"]).total == 1
    assert search.(["thick", "gastos"]).total == 0
    assert search.(["ruiz", "portatil"]).total == 1
  end

  test "AC3 the tiles count everything that matches, not only the page" do
    {w, _} = base()
    a = agent(w, "pedro", "Claude laptop")
    for n <- 1..3, do: ask(a, "pedro", "Nobody wrote this #{n}?")
    ask(a, "pedro", "Wool is 8 cm thick in zone B.")
    propose(a, "pedro", "building-solutions", "Anchors are stainless steel A4.")

    r = activity(w, "pedro", %{limit: 2})
    assert length(r.items) == 2
    assert %{actions: 5, asks: 4, gaps: 3, proposals: 1} = r.tiles

    assert %{actions: 3, asks: 3, gaps: 3} = activity(w, "pedro", %{result: :gap}).tiles
  end

  # ── AC4 ──────────────────────────────────────────────────────────────────────────────────────

  test "AC4 another person's question has its area and result, and no text; nor is it searchable" do
    {w, _} = base()
    ask(agent(w, "marta", "Informe semanal"), "marta", "What is Marta's secret salary question?")
    ask(agent(w, "pedro", "Claude laptop"), "pedro", "Where is the wool order?")

    network = activity(w, "pedro", %{scope: :network})
    [mine, hers] = Enum.sort_by(network.items, & &1.actor, :desc)

    assert hers.actor == "marta" and hers.object == nil and hers.area == "projects" and
             hers.result == :gap

    assert mine.object == "Where is the wool order?"

    assert activity(w, "pedro", %{scope: :network, keywords: ["salary"]}).total == 0
    assert activity(w, "marta", %{scope: :network, keywords: ["salary"]}).total == 1
    assert activity(w, "pedro", %{scope: :network, keywords: ["wool"]}).total == 1
  end

  test "AC4 what concerns an area, claim, document or work the actor cannot see is not listed nor counted" do
    w = hidden_world()
    m = agent(w, "marta", "Informe semanal")

    ask(m, "marta", "A question about the site?")
    propose(m, "marta", "projects", "The site closes at six.")
    deposit(m, "marta", "Plan reservado")
    work(m, "marta", "Trabajo reservado")
    propose(m, "marta", "building-solutions", "Anchors are stainless steel A4.")

    assert activity(w, "marta", %{scope: :network}).total == 5

    for r <- [
          activity(w, "pedro", %{scope: :network}),
          activity(w, "pedro", %{scope: :network, kind: :ask}),
          activity(w, "pedro", %{scope: :network, agent: "Informe semanal"})
        ] do
      assert Enum.all?(
               r.items,
               &(&1.area == "building-solutions" or (&1.kind == :ask and is_nil(&1.area)))
             )

      refute Enum.any?(
               r.items,
               &(&1.object in ["The site closes at six.", "Plan reservado", "Trabajo reservado"])
             )
    end

    assert %{actions: 1, proposals: 1} = activity(w, "pedro", %{scope: :network}).tiles
    assert activity(w, "pedro", %{scope: :network}).agents == ["Informe semanal"]
  end

  test "AC4 a handoff is listed only for who sent it or received it" do
    {w, _} = base()
    m = agent(w, "marta", "Informe semanal")

    {:ok, _} =
      Send.run(m.d, "marta", %{request_id: req(), to: "ana", area: "projects", text: "Look."}, %{
        key: "muse",
        key_id: "k"
      })

    for who <- ["marta", "ana"] do
      r = activity(w, who, %{scope: :network})
      assert verbs(r) == [:handoff_sent]
      assert hd(r.items).object == nil
    end

    assert activity(w, "pedro", %{scope: :network}).total == 0
  end

  # ── results and links ────────────────────────────────────────────────────────────────────────

  test "AC2 a proposal is pending until it is decided; deciding is an action of its own" do
    {w, _} = base()
    luis = agent(w, "luis", "Agente de normas")
    pedro = agent(w, "pedro", "Claude laptop")

    kept = propose(pedro, "pedro", "regulations", "CTE DB-HE: transmittance in zone B is 0.41.")
    dropped = propose(pedro, "pedro", "regulations", "CTE DB-HE: nothing applies in zone C.")

    pending = activity(w, "pedro", %{kind: :propose})
    assert Enum.map(pending.items, & &1.result) == [:pending, :pending]

    {:ok, _} = Decide.run(luis.d, "luis", %{request_id: req(), ids: [kept], action: :approve})
    tick(w)

    {:ok, _} =
      Decide.run(luis.d, "luis", %{
        request_id: req(),
        ids: [dropped],
        action: :reject,
        reason: "No."
      })

    r = activity(w, "pedro", %{scope: :network})
    proposals = Enum.filter(r.items, &(&1.kind == :propose))
    assert Enum.sort(Enum.map(proposals, & &1.result)) == [:no, :ok]

    assert [
             %{verb: :rejected, result: :no, object: "CTE DB-HE: nothing applies in zone C."},
             %{verb: :approved, result: :ok}
           ] =
             Enum.filter(r.items, &(&1.kind == :decide))

    assert Enum.all?(r.items, &match?({:claim, _}, &1.link))
  end

  test "AC2 a dispute is pending until it is resolved, and a published claim says so" do
    {w, claim} = base()
    a = agent(w, "pedro", "Claude laptop")

    {:ok, _} =
      Dispute.run(a.d, "pedro", %{request_id: req(), id: claim, type: :doubtful, reason: "Old."})

    tick(w)
    propose(a, "pedro", "projects", "The site opens at 8:00.")

    r = activity(w, "pedro")

    assert [
             %{verb: :published, result: :ok, object: "The site opens at 8:00."},
             %{verb: :disputed, result: :pending}
           ] = r.items

    assert [%{link: {:claim, ^claim}}] = Enum.filter(r.items, &(&1.kind == :dispute))
  end

  test "AC2 resolving a dispute is a decision on the claim it was about, and closes the dispute" do
    {w, claim} = base()
    pedro = agent(w, "pedro", "Claude laptop")
    marta = agent(w, "marta", "Informe semanal")

    {:ok, %{dispute_id: dispute}} =
      Dispute.run(pedro.d, "pedro", %{
        request_id: req(),
        id: claim,
        type: :doubtful,
        reason: "Old."
      })

    tick(w)

    {:ok, _} =
      Decide.run(marta.d, "marta", %{
        request_id: req(),
        ids: [dispute],
        action: :approve,
        reason: "Checked: 8 cm is right."
      })

    r = activity(w, "pedro", %{scope: :network})

    assert [
             %{
               verb: :resolved,
               kind: :decide,
               result: :ok,
               object: "Wool is 8 cm thick in zone B.",
               link: {:claim, ^claim},
               via: "Informe semanal"
             },
             %{verb: :disputed, result: :ok, via: "Claude laptop"}
           ] = r.items
  end

  # ── AC6 ──────────────────────────────────────────────────────────────────────────────────────

  defp spend(w, actor, cost, extra \\ %{}) do
    entry =
      Map.merge(
        %{
          at: now(w),
          actor_id: actor,
          kind: "chat",
          operation: "ask",
          model: "m",
          cost: Decimal.new(cost)
        },
        extra
      )

    :ok = AiUsage.record(w.d.scope, entry)
  end

  test "AC6 the cost is mine in my agents, and the network's only when the edge says it may be read" do
    {w, _} = base()
    ask(agent(w, "pedro", "Claude laptop"), "pedro", "Anything?")
    spend(w, "pedro", "0.002")
    spend(w, "marta", "0.005")

    assert Decimal.equal?(activity(w, "pedro").tiles.cost, "0.002")
    assert activity(w, "pedro", %{scope: :network}).tiles.cost == nil

    network = activity(w, "pedro", %{scope: :network}, %{network_costs: true})
    assert Decimal.equal?(network.tiles.cost, "0.007")
  end

  test "AC6 the cost leaves out what is outside the period" do
    {w, _} = base()
    spend(w, "pedro", "0.002")
    tick(w, 3 * 24 * 60)
    spend(w, "pedro", "0.004")
    tick(w, 6 * 24 * 60)

    assert Decimal.equal?(activity(w, "pedro", %{period: 7}).tiles.cost, "0.004")
    assert Decimal.equal?(activity(w, "pedro", %{period: 30}).tiles.cost, "0.006")
  end

  test "AC5 a document shows what its own calls cost, and a question shows none" do
    {w, _} = base()
    a = agent(w, "pedro", "Claude laptop")
    doc = deposit(a, "pedro", "Plan de obra")
    spend(w, "pedro", "0.01", %{document_id: doc})
    spend(w, "pedro", "0.02", %{document_id: doc})
    ask(a, "pedro", "Anything?")
    spend(w, "pedro", "0.5")

    r = activity(w, "pedro")
    [question, document] = r.items
    assert question.cost == nil
    assert Decimal.equal?(document.cost, "0.03")
    assert document.link == {:document, doc}
  end

  # ── the question itself ──────────────────────────────────────────────────────────────────────

  test "AC2 a period, a limit, a kind or a cursor that does not exist is refused" do
    {w, _} = base()

    for cmd <- [
          %{period: 3},
          %{limit: 0},
          %{limit: 21},
          %{kind: :dance},
          %{result: :maybe},
          %{scope: :world},
          %{cursor: "garbage"}
        ] do
      assert {:error, %{code: code}} = ListActivity.run(w.d, "pedro", cmd)
      assert code in [:invalid_input, :invalid_cursor]
    end
  end

  test "AC7 nothing in the answer carries a vector or a stored question for another person" do
    {w, _} = base()
    ask(agent(w, "marta", "Informe semanal"), "marta", "A private question?")

    [item] = activity(w, "pedro", %{scope: :network}).items
    refute Map.has_key?(item, :vector)
    refute inspect(item) =~ "private question"
  end
end
