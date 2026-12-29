defmodule Tejente.Knowledge.CatchUpPropertiesTest do
  @moduledoc """
  CH18, CH19 (SPRINT-146): an agent that follows `nextSince` and keeps what it is told ends believing what
  stands, whatever happened and whenever it asked. Random histories through the real use cases, where
  the agent's key writes too, others take back, areas move and writes are committed late.
  """
  use ExUnit.Case, async: true
  use ExUnitProperties

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Claims.Application.{Decide, ExpireClaims, MoveClaim, Propose}
  alias Tejente.Knowledge.Disputes.Application.Dispute
  alias Tejente.Knowledge.Graph.Application.Link
  alias Tejente.Knowledge.History.Application.CatchUp
  alias Tejente.Knowledge.Shared.Application.Context
  alias Tejente.Knowledge.Shared.Domain.Area
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.Knowledge.Test.InMemory.{Clock, Env, OMap}

  # `pedro`, who asks, does not see `vault`; what `@key` writes, he knows as it left it
  @areas ~w(building-solutions projects vault)
  @agent "pedro"
  @key "k_agent"

  defp world do
    vault = %Area{
      id: "vault",
      owner: "role:partner",
      policy: policy(level: :open, default_visibility: "role:partner")
    }

    Fixture.setup(areas: Fixture.areas() ++ [vault], now: ~U[2026-12-01 10:00:00.000Z])
  end

  # ── what happens ───────────────────────────────────────────────────────────

  defp claim, do: integer(0..5)

  defp write do
    frequency([
      {2, tuple({constant(:publish), member_of(@areas)})},
      {3, tuple({constant(:change), claim(), integer(1..2)})},
      {3, tuple({constant(:archive), claim()})},
      {3, tuple({constant(:undo), claim()})},
      {2, tuple({constant(:dispute), claim()})},
      {2, tuple({constant(:settle), claim(), member_of([:approve, :archive])})},
      {2, tuple({constant(:move), claim(), member_of(@areas)})},
      {1, tuple({constant(:depend), claim(), claim()})},
      {1, tuple({constant(:merge), claim(), claim()})},
      {2, tuple({constant(:lapse), claim()})},
      {1, tuple({constant(:renew), claim()})}
    ])
  end

  # by somebody else or by the agent's key; in time, or committed after the agent asked
  defp op do
    frequency([
      {6, constant(:ask)},
      {5, tuple({constant(:wait), member_of([1, 60, 200, 299, 300, 301, 4000, 86_400])})},
      {14, write()},
      {8, tuple({constant(:own), write()})},
      {2, tuple({constant(:late), write()})},
      {1, tuple({constant(:late), tuple({constant(:own), write()})})}
    ])
  end

  defp owner("vault"), do: "marta"
  defp owner(area), do: owner_of(area)

  defp claims(w) do
    OMap.values(Env.db(w.d.scope).claims)
    |> Enum.reject(&(&1.kind in [:change, :move]))
  end

  defp nth(w, n), do: Enum.at(claims(w), n)

  # whatever a use case refuses simply did not happen
  defp decide(w, actor, action, id, extra \\ %{}) do
    cmd =
      Map.merge(%{request_id: req(), ids: [id], action: action, reason: "Because."}, extra)

    Decide.run(w.d, actor, cmd)
  end

  defp with_claim(w, n, fun) do
    case nth(w, n) do
      nil -> :nothing
      claim -> fun.(claim)
    end
  end

  defp publish(w, area) do
    author = if area == @areas |> hd(), do: "pedro", else: "marta"
    name = "Rule #{length(claims(w))} says 0."

    case Propose.run(w.d, author, cmd(area: area, text: name, visibility: "internal")) do
      {:ok, %{status: :queued, claim_id: id}} -> decide(w, owner(area), :approve, id)
      other -> other
    end
  end

  defp apply_op(w, {:publish, area}) do
    if length(claims(w)) < 6, do: publish(w, area)
  end

  defp apply_op(w, {:wait, seconds}),
    do: Clock.set(w.env, DateTime.add(Clock.now(w.d.scope), seconds))

  defp apply_op(w, {:change, n, value}) do
    with_claim(w, n, fn claim ->
      text = String.replace(claim.text, ~r/says \d/, "says #{value}")
      fields = cmd(area: claim.area, type: :change, about: claim.id, text: text)

      case Propose.run(w.d, "marta", fields) do
        {:ok, %{status: :queued, claim_id: id}} -> decide(w, owner(claim.area), :approve, id)
        other -> other
      end
    end)
  end

  defp apply_op(w, {:archive, n}),
    do: with_claim(w, n, &decide(w, owner(&1.area), :archive, &1.id))

  defp apply_op(w, {:undo, n}),
    do: with_claim(w, n, &decide(w, owner(&1.area), :undo, &1.id))

  defp apply_op(w, {:dispute, n}) do
    with_claim(w, n, fn claim ->
      cmd = %{request_id: req(), id: claim.id, type: :doubtful, reason: "Says who?"}
      Dispute.run(w.d, "rosa", cmd)
    end)
  end

  defp apply_op(w, {:settle, n, action}) do
    with_claim(w, n, fn claim ->
      for dispute <- w.d.disputes.find_open_involving(w.d.scope, claim.id),
          do: decide(w, owner(claim.area), action, dispute.id)
    end)
  end

  defp apply_op(w, {:move, n, area}) do
    with_claim(w, n, fn claim ->
      cmd = %{request_id: req(), id: claim.id, area: area, reason: "It belongs there."}

      case MoveClaim.run(w.d, "marta", cmd) do
        {:ok, %{status: :queued, proposal_id: id}} -> decide(w, owner(area), :approve, id)
        other -> other
      end
    end)
  end

  defp apply_op(w, {:depend, a, b}) do
    with_claim(w, a, fn from ->
      with_claim(w, b, fn to ->
        cmd = %{request_id: req(), from: from.id, to: to.id, type: :depends_on}
        Link.run(w.d, "ana", cmd)
      end)
    end)
  end

  defp apply_op(w, {:merge, a, b}) do
    with_claim(w, a, fn from ->
      with_claim(w, b, fn to ->
        decide(w, owner(from.area), :merge, from.id, %{merge_into: to.id})
      end)
    end)
  end

  # renewed for a minute; `run/3` lets the sweep of the next hour find it lapsed
  defp apply_op(w, {:lapse, n}) do
    with_claim(w, n, fn claim ->
      until = DateTime.add(Clock.now(w.d.scope), 60)
      decide(w, owner(claim.area), :renew, claim.id, %{valid_until: until})
    end)
  end

  defp apply_op(w, {:renew, n}),
    do: with_claim(w, n, &decide(w, owner(&1.area), :renew, &1.id))

  defp run(w, agent, :ask), do: ask(w, agent)

  # what the key writes it knows as it left it, the claims the cascade reached included (`effects`)
  defp run(w, agent, {:own, op}) do
    mine = put_in(w.d.scope.caller, %{actor: @agent, api_key_id: @key})
    before = standing(w)
    apply_op(mine, op)
    left = for {id, claim} <- standing(w), before[id] != claim, into: %{}, do: {id, claim}
    sweep(w, op)
    %{agent | believes: Map.merge(agent.believes, left)}
  end

  # dated before the agent asked, and committed after: it saw nothing of it
  defp run(w, agent, {:late, op}) do
    apply_op(w, {:wait, 20})
    asked = Clock.now(w.d.scope)
    agent = ask(w, agent)
    Clock.set(w.env, DateTime.add(asked, -10))
    agent = run(w, agent, op)
    if DateTime.before?(Clock.now(w.d.scope), asked), do: Clock.set(w.env, asked)
    agent
  end

  defp run(w, agent, op) do
    apply_op(w, op)
    sweep(w, op)
    agent
  end

  defp sweep(w, {:lapse, _}) do
    apply_op(w, {:wait, 4000})
    ExpireClaims.run(w.d)
  end

  defp sweep(_w, _op), do: :ok

  # ── what the agent keeps ───────────────────────────────────────────────────

  defp ask(w, agent) do
    mine = put_in(w.d.scope.caller, %{actor: @agent, api_key_id: @key})
    {:ok, result} = CatchUp.run(mine.d, @agent, %{since: agent.since})
    assert Map.get(result, :more, 0) == 0

    believes =
      Enum.reduce(result[:top] || [], agent.believes, fn item, believes ->
        kinds = [item.change | item[:also] || []]
        state = told_state(kinds, believes[item.id])
        Map.put(believes, item.id, %{state: state, text: item.text, area: item.area})
      end)

    %{since: result.next_since, believes: believes}
  end

  # the first of these that is told says where it stands; a change of text or area alone leaves it
  @says [
    archived: :archived,
    disputed: :disputed,
    in_doubt: :suspect,
    expired: :expired,
    valid_again: :active,
    new: :active
  ]

  defp told_state(kinds, before) do
    kept = (before && before.state) || :active
    Enum.find_value(@says, kept, fn {kind, state} -> kind in kinds && state end)
  end

  # what stands of every claim the agent sees today
  defp standing(w) do
    actor = Context.resolve!(w.d, @agent)

    for claim <- claims(w),
        Context.can_see_area?(w.d, actor, claim.area),
        Context.can_see?(w.d, actor, %{claim | context: []}),
        claim.state not in [:proposed, :rejected],
        into: %{},
        do: {claim.id, %{state: claim.state, text: claim.text, area: claim.area}}
  end

  defp wrong(stands, believes) do
    for {id, claim} <- stands, not right?(claim, believes[id]), do: {id, claim, believes[id]}
  end

  # what it never heard of and is archived, it does not believe
  defp right?(%{state: :archived}, nil), do: true
  defp right?(%{state: :archived}, %{state: state}), do: state == :archived
  defp right?(claim, believed), do: claim == believed

  # 18 s alone; next to the other suites, on the four cores of the CI, it went over the 60 s of a test
  @tag timeout: 240_000
  property "CH18 CH19 who follows nextSince ends believing what stands" do
    check all(ops <- list_of(op(), min_length: 5, max_length: 60), max_runs: 1000) do
      w = world()
      for area <- ~w(building-solutions projects building-solutions), do: publish(w, area)
      apply_op(w, {:wait, 86_400})
      agent = %{since: Clock.now(w.d.scope), believes: standing(w)}

      agent =
        Enum.reduce(ops, agent, fn op, agent ->
          # no two operations at the same instant
          apply_op(w, {:wait, 1})

          run(w, agent, op)
        end)

      apply_op(w, {:wait, 1})
      agent = ask(w, agent)

      assert wrong(standing(w), agent.believes) == []
    end
  end
end
