defmodule Tejente.Knowledge.DecideDryRunTest do
  # SPRINT-140: decide with dryRun runs the real decision and undoes it.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Test.DryRunWorld, as: World
  alias Tejente.Knowledge.Test.FlakyGraph
  alias Tejente.Knowledge.Test.InMemory.{Env, HashingEmbedder}

  defmodule DownEmbedder do
    @moduledoc false
    defdelegate model(scope), to: HashingEmbedder
    def embed(_scope, _texts, _input), do: {:error, :down}
  end

  defp world do
    w = setup()
    {w, World.build(w)}
  end

  # everything the network holds, in the transaction or out of it; the meters of the AI are what a
  # simulated approval does spend
  defp snapshot(w), do: w.d.scope |> Env.net() |> Map.drop([:ai_usage, :usage])

  defp run(w, actor, cmd) do
    {:ok, res} = Decide.run(w.d, actor, Map.put_new_lazy(cmd, :request_id, &req/0))
    res
  end

  defp simulate(w, actor, cmd), do: run(w, actor, Map.put(cmd, :dry_run, true))
  defp item(res), do: hd(res.results)

  defp labels, do: Enum.map(World.decisions(ids_of_nothing()), &elem(&1, 0))

  defp ids_of_nothing do
    Map.from_keys(
      ~w(base change fresh refused renewable kept merged move doubt clash)a,
      "claim_none"
    )
  end

  defp decision(ids, label), do: Enum.find(World.decisions(ids), &(elem(&1, 0) == label))

  describe "a simulation" do
    test "DE10 leaves everything as it was, for each action on claims, disputes and gaps" do
      {w, ids} = world()

      for {label, actor, cmd} <- World.decisions(ids) do
        before = snapshot(w)
        res = simulate(w, actor, cmd)

        assert %{ok: true} = item(res), "#{label}: #{inspect(item(res))}"
        assert res.dry_run
        assert snapshot(w) == before, "#{label} left something behind"
      end
    end

    test "DE11 says the same as deciding on the same state does, for each action" do
      for label <- labels() do
        {w, ids} = world()
        {^label, actor, cmd} = decision(ids, label)

        simulated = simulate(w, actor, cmd)
        decided = run(w, actor, cmd)

        assert item(decided).ok, "#{label}: #{inspect(item(decided))}"
        assert simulated.results == decided.results, label
        refute Map.has_key?(decided, :dry_run)
      end
    end

    test "DE12 neither reads nor stores the answer of its requestId" do
      {w, ids} = world()
      cmd = %{request_id: req(), ids: [ids.base], action: :archive, reason: "Obsolete."}

      assert %{ok: true} = item(simulate(w, "ana", cmd))
      assert db(w).idempotency |> Map.keys() |> Enum.filter(&(&1 =~ cmd.request_id)) == []
      assert %{ok: true} = item(run(w, "ana", cmd))
      assert claim(w, ids.base).state == :archived

      # the same id, already used to decide: the present state is what is simulated
      assert %{ok: false, error: %{code: :invalid_transition}} = item(simulate(w, "ana", cmd))
      # and deciding again still gives the stored answer
      assert %{ok: true} = item(run(w, "ana", cmd))
    end

    test "DE13 runs without the reason of a reject or an archive and says that deciding needs one" do
      for {label, key} <- [{"reject", :refused}, {"archive", :base}] do
        {w, ids} = world()
        {^label, actor, cmd} = decision(ids, label)
        cmd = Map.delete(cmd, :reason)
        before = snapshot(w)

        assert %{ok: true, needs_reason: true} = item(simulate(w, actor, cmd))
        assert snapshot(w) == before

        assert %{ok: false, error: %{code: :reason_required}} = item(run(w, actor, cmd))
        assert claim(w, ids[key]).state != :archived
      end

      {w, ids} = world()
      cmd = %{ids: [ids.doubt], action: :archive, reason: "  "}
      assert %{ok: true, needs_reason: true} = item(simulate(w, "ana", cmd))
      assert %{error: %{code: :reason_required}} = item(run(w, "ana", cmd))

      with_reason = %{ids: [ids.base], action: :archive, reason: "Obsolete."}
      refute Map.has_key?(item(simulate(w, "ana", with_reason)), :needs_reason)
    end

    test "DE14 refuses what cannot be simulated the same whether it exists or not, writing nothing" do
      {w, ids} = world()

      for prefix <- ~w(skillv pointer ptrr wfv areq), action <- [:approve, :reject] do
        id = "#{prefix}_#{System.unique_integer([:positive])}"
        cmd = %{request_id: req(), ids: [ids.fresh, id], action: action, dry_run: true}
        before = snapshot(w)

        assert {:error, %{code: :invalid_input, message: message}} = Decide.run(w.d, "ana", cmd)
        assert message =~ id
        assert snapshot(w) == before
      end

      # an id of no kind answers what deciding answers
      cmd = %{ids: ["nothing_1"], action: :approve}
      assert %{error: %{code: :unknown_target}} = item(simulate(w, "ana", cmd))
    end

    test "DE10 is refused to who may not decide, with the error of deciding" do
      {w, ids} = world()

      for actor <- ["pedro", "agent:minutes"], {label, _, cmd} <- World.decisions(ids) do
        before = snapshot(w)
        simulated = item(simulate(w, actor, cmd))
        assert snapshot(w) == before
        assert %{ok: false} = simulated, "#{actor} #{label}"
        assert simulated == item(run(w, actor, cmd))
      end

      assert {:error, %{code: :unknown_actor}} =
               Decide.run(w.d, "nobody", %{
                 request_id: req(),
                 ids: [ids.base],
                 action: :renew,
                 dry_run: true
               })
    end

    test "DE10 is refused when the batch would be refused" do
      {w, ids} = world()
      cmd = %{ids: [ids.fresh, ids.change], action: :approve}
      before = snapshot(w)

      for dry_run <- [true, false] do
        command = Map.merge(cmd, %{request_id: req(), dry_run: dry_run})

        assert {:error, %{code: :invalid_input, message: message}} =
                 Decide.run(w.d, "ana", command)

        assert message =~ ids.change
      end

      assert snapshot(w) == before
    end

    test "DE10 simulates each id of a batch alone, on the present state" do
      {w, ids} = world()
      cmd = %{ids: [ids.base, ids.base], action: :archive, reason: "Obsolete."}

      assert [%{ok: true, effects: effects}, %{ok: true, effects: effects}] =
               simulate(w, "ana", cmd).results
    end

    test "DE10 fails as deciding would when the embedder fails" do
      {w, ids} = world()
      w = %{w | d: %{w.d | embedder: DownEmbedder}}
      cmd = %{ids: [ids.fresh], action: :approve}
      before = snapshot(w)

      simulated = item(simulate(w, "ana", cmd))
      assert %{ok: false, error: %{code: :embedding_failed}} = simulated
      assert snapshot(w) == before
      assert simulated == item(run(w, "ana", cmd))
    end

    test "DE10 reports an error halfway as an error, not as a simulation that went well" do
      {w, ids} = world()
      w = %{w | d: %{w.d | graph: FlakyGraph}}
      cmd = %{ids: [ids.base], action: :archive, reason: "Obsolete."}
      before = snapshot(w)

      # the first walk locks, the second runs inside the transaction
      FlakyGraph.arm(2)

      assert %{ok: false, effects: [], error: %{code: :internal_error}} =
               item(simulate(w, "ana", cmd))

      assert snapshot(w) == before
    end

    test "DE10 treats any dryRun but false or nothing as a simulation" do
      {w, ids} = world()
      before = snapshot(w)

      for forged <- ["false", "no", 0, %{}] do
        cmd = %{ids: [ids.base], action: :archive, reason: "Obsolete.", dry_run: forged}
        assert %{dry_run: true} = run(w, "ana", cmd)
      end

      assert snapshot(w) == before
    end

    test "DE10 is refused on a suspended network, as deciding is" do
      {w, ids} = world()
      Env.update_net(w.d.scope, &%{&1 | status: :suspended})
      cmd = %{request_id: req(), ids: [ids.base], action: :renew, dry_run: true}

      assert {:error, %{code: :network_suspended}} = Decide.run(w.d, "ana", cmd)
    end
  end

  describe "the effects of a decision" do
    test "DE15 approving a change names what becomes suspect" do
      {w, ids} = world()
      effects = item(run(w, "ana", %{ids: [ids.change], action: :approve})).effects

      assert hd(effects) == "#{ids.base} active (v2)"
      assert Enum.sort(tl(effects)) == Enum.sort(["#{ids.wall} suspect", "#{ids.site} suspect"])
    end

    test "DE15 approving what answers a gap names it and how many are told" do
      {w, ids} = world()

      assert item(run(w, "ana", %{ids: [ids.fresh], action: :approve})).effects == [
               "#{ids.fresh} active (v1)",
               "gap_answered resolved, 2 people who asked are told"
             ]

      World.gap(w, "gap_one", state: :proposed, proposal: ids.refused)

      effects = item(run(w, "ana", %{ids: [ids.refused], action: :approve})).effects
      assert "gap_one resolved, 1 person who asked is told" in effects
    end

    test "DE15 approving what something linked to names what inherits its doubt" do
      {w, _ids} = world()
      root = active_claim(w, area: "building-solutions", text: "Cellars are ventilated.")
      cause = Tejente.Knowledge.Shared.Domain.SuspicionCause.new("claim_old", :change, "v2")

      :ok =
        w.d.claims.save(tx(w.d), %{claim(w, root) | state: :suspect, suspicion_causes: [cause]})

      pending =
        World.propose(w, "pedro", area: "building-solutions", text: "Cellars hold wine.")

      :ok = w.d.claims.save(tx(w.d), %{claim(w, pending) | pending_links: [root]})

      waiting =
        active_claim(w, area: "building-solutions", text: "The Ruzafa cellar holds wine.")

      link(w, waiting, pending)

      effects = item(run(w, "ana", %{ids: [pending], action: :approve})).effects

      assert effects == ["#{pending} active (v1)", "#{waiting} suspect"]
    end

    test "DE16 merging says how many links move" do
      {w, ids} = world()
      cmd = %{ids: [ids.merged], action: :merge, merge_into: ids.kept}

      assert item(run(w, "ana", cmd)).effects == [
               "#{ids.merged} merged into #{ids.kept}",
               "2 links moved",
               "dispute_twin closed (merged)"
             ]
    end

    test "DE16 the link between the two claims merged is not one that moves" do
      {w, ids} = world()
      link(w, ids.merged, ids.kept)
      cmd = %{ids: [ids.merged], action: :merge, merge_into: ids.kept}

      assert "2 links moved" in item(run(w, "ana", cmd)).effects
    end

    test "DE16 a link the survivor already has is dropped, not moved" do
      for dry_run <- [true, false] do
        {w, ids} = world()

        # the survivor already has both: what `ids.frame` uses it for, and the client it applies to
        link(w, ids.frame, ids.kept)
        link(w, ids.kept, "client:ruzafa", :applies)
        cmd = %{ids: [ids.merged], action: :merge, merge_into: ids.kept, dry_run: dry_run}

        assert "0 links moved" in item(run(w, "ana", cmd)).effects
      end

      # the same other end by another type is a link of its own
      {w, ids} = world()
      link(w, ids.frame, ids.kept, :uses)
      cmd = %{ids: [ids.merged], action: :merge, merge_into: ids.kept}
      assert "2 links moved" in item(run(w, "ana", cmd)).effects
    end

    test "DE17 counts the claims reached by area, and they add up to those named" do
      {w, ids} = world()

      for {label, actor, cmd} <- World.decisions(ids) do
        simulated = item(simulate(w, actor, cmd))

        named =
          for effect <- simulated.effects,
              [_, id] <- [Regex.run(~r/^(\S+) (?:suspect|cause removed)$/, effect)],
              uniq: true,
              do: id

        counted = simulated |> Map.get(:by_area, []) |> Enum.sum_by(& &1.claims)
        assert counted == length(named), label

        for %{area: area, claims: n} <- Map.get(simulated, :by_area, []) do
          assert n == Enum.count(named, &(claim(w, &1).area == area)), label
        end
      end

      assert item(simulate(w, "ana", %{ids: [ids.base], action: :archive})).by_area == [
               %{area: "building-solutions", claims: 1},
               %{area: "projects", claims: 1}
             ]
    end

    test "DE18 gives the fixed notice with what can reach other claims, reached or not" do
      {w, ids} = world()
      notice = "There may be other claims affected that you cannot see."

      for {label, actor, cmd} <- World.decisions(ids) do
        simulated = item(simulate(w, actor, cmd))
        reaches? = cmd.action in [:approve, :renew, :archive, :merge]

        if reaches?,
          do: assert(simulated.notice == notice, label),
          else: refute(Map.has_key?(simulated, :notice), label)

        assert Map.has_key?(simulated, :by_area) == reaches?, label
      end

      # a claim nothing depends on has it too
      assert %{notice: ^notice, by_area: []} =
               item(simulate(w, "ana", %{ids: [ids.kept], action: :renew}))
    end
  end

  describe "what the decider does not see" do
    # `secret` is read by the director alone; ana decides in `building-solutions` and does not see it
    defp secret_world do
      hidden = %Tejente.Knowledge.Shared.Domain.Area{
        id: "secret",
        owner: "role:director",
        policy: policy(level: :open, default_visibility: "role:director")
      }

      w =
        Tejente.Knowledge.Test.Fixture.setup(
          areas: areas() ++ [hidden],
          actors: actors() ++ [%{id: "dora", kind: :person, roles: ["role:director"]}]
        )

      {w, World.build(w)}
    end

    defp hidden_claim(w, text), do: World.propose(w, "dora", area: "secret", text: text)

    # for each decision, what the decider reads of it: with and without what it cannot see
    defp answers(w, ids, label) do
      {^label, actor, cmd} = decision(ids, label)
      {item(simulate(w, actor, cmd)), item(run(w, actor, cmd))}
    end

    defp same_without_names(answer, ids) do
      names = Map.new(ids, fn {name, id} -> {id, "<#{name}>"} end)

      %{
        answer
        | id: names[answer.id] || answer.id,
          effects:
            Enum.map(answer.effects, fn effect ->
              Enum.reduce(names, effect, fn {id, name}, text ->
                String.replace(text, id, name)
              end)
            end)
      }
    end

    # hangs from what each decision reaches something that ana cannot see
    defp hide(w, ids, "archive") do
      hidden = hidden_claim(w, "The vault uses the roof membrane.")
      link(w, hidden, ids.base)
      [hidden]
    end

    defp hide(w, ids, "approve a change"), do: hide(w, ids, "archive")

    defp hide(w, ids, "renew") do
      hidden = hidden_claim(w, "The vault ramp follows the ramp slope.")
      link(w, hidden, ids.renewable)
      cause = Tejente.Knowledge.Shared.Domain.SuspicionCause.new(ids.renewable, :change, "v2")

      :ok =
        w.d.claims.save(tx(w.d), %{claim(w, hidden) | state: :suspect, suspicion_causes: [cause]})

      [hidden]
    end

    defp hide(w, ids, "approve a new claim") do
      World.gap(w, "gap_secret",
        area: "secret",
        state: :proposed,
        proposal: ids.fresh,
        requesters: ["dora"]
      )

      ["gap_secret"]
    end

    defp hide(w, ids, "merge") do
      hidden = hidden_claim(w, "The vault windows use triple glazing.")
      link(w, hidden, ids.merged)
      World.duplicate(w, "dispute_secret", hidden, ids.merged)
      [hidden, "dispute_secret"]
    end

    defp hide(w, ids, label) when label in ["dismiss a doubt", "uphold a doubt"] do
      hidden = hidden_claim(w, "The vault gutter follows the gutter rule.")
      link(w, hidden, ids.doubted)
      open = w.d.disputes.get(w.d.scope, ids.doubt)
      cause = Tejente.Knowledge.Shared.Domain.SuspicionCause.new(ids.doubted, :dispute, open.id)

      :ok =
        w.d.claims.save(tx(w.d), %{claim(w, hidden) | state: :suspect, suspicion_causes: [cause]})

      [hidden]
    end

    for label <- [
          "archive",
          "approve a change",
          "renew",
          "approve a new claim",
          "merge",
          "dismiss a doubt",
          "uphold a doubt"
        ] do
      test "DE19 #{label}: what is hidden gets no id and no count, in the simulation and deciding" do
        label = unquote(label)
        {plain, plain_ids} = secret_world()
        {w, ids} = secret_world()
        hidden = hide(w, ids, label)

        {simulated, decided} = answers(w, ids, label)
        {plain_simulated, plain_decided} = answers(plain, plain_ids, label)

        assert simulated.ok and decided.ok, inspect({simulated, decided})

        for id <- hidden, answer <- [simulated, decided] do
          refute inspect(answer) =~ id
        end

        assert same_without_names(simulated, ids) ==
                 same_without_names(plain_simulated, plain_ids)

        assert same_without_names(decided, ids) == same_without_names(plain_decided, plain_ids)
      end
    end

    test "DE19 the hidden claim does become suspect when deciding" do
      {w, ids} = secret_world()
      [hidden] = hide(w, ids, "archive")
      {_, actor, cmd} = decision(ids, "archive")

      simulate(w, actor, cmd)
      assert claim(w, hidden).state == :active
      run(w, actor, cmd)
      assert claim(w, hidden).state == :suspect
    end

    test "DE19 the other claim of a contradiction is not named" do
      for action <- [:approve, :archive] do
        {w, ids} = secret_world()
        hidden = hidden_claim(w, "The vault lift is serviced every week.")

        clash =
          World.dispute(w, "dora", id: ids.wall, against: hidden, type: :contradiction)

        cmd = %{ids: [clash], action: action, reason: "Right."}

        for answer <- [item(simulate(w, "ana", cmd)), item(run(w, "ana", cmd))] do
          assert answer.ok
          refute inspect(answer) =~ hidden
          assert Enum.any?(answer.effects, &String.starts_with?(&1, ids.wall))
        end

        assert claim(w, hidden).state == :active
      end
    end

    test "DE19 who does see it is told" do
      {w, ids} = secret_world()
      [hidden] = hide(w, ids, "archive")
      World.gap(w, "gap_secret", area: "secret", state: :proposed, proposal: ids.fresh)

      auditor = %{id: "ana", kind: :person, roles: ["role:site-manager", "role:director"]}
      Env.update_net(w.d.scope, &put_in(&1, [:actors, "ana"], auditor))

      {_, actor, cmd} = decision(ids, "archive")
      assert "#{hidden} suspect" in item(simulate(w, actor, cmd)).effects

      {_, actor, cmd} = decision(ids, "approve a new claim")
      effects = item(simulate(w, actor, cmd)).effects
      assert "gap_secret resolved, 1 person who asked is told" in effects
    end
  end
end
