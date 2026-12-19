defmodule Tejente.Knowledge.MoveClaimTest do
  @moduledoc "MV1–MV5 (request 11): a claim changes house and keeps everything else."
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Claims.Application.{Decide, MoveClaim}
  alias Tejente.Knowledge.Disputes.Application.Dispute
  alias Tejente.Knowledge.Graph.Application.Link
  alias Tejente.Knowledge.History.Application.History
  alias Tejente.Knowledge.Search.Application.{Explore, Search}
  alias Tejente.Knowledge.Subscriptions.Application.Subscribe
  alias Tejente.Knowledge.Test.InMemory.Clock

  @wool "Ventilated facade insulation uses 8 cm mineral wool in zone B."
  @until ~U[2027-09-01 00:00:00Z]

  defp world(opts \\ []), do: Tejente.Knowledge.Test.Fixture.setup(opts)

  defp move(w, actor, id, area, reason \\ "It belongs with the project documents.") do
    MoveClaim.run(w.d, actor, %{request_id: req(), id: id, area: area, reason: reason})
  end

  defp found(w, actor, question, area) do
    {:ok, r} = Search.run(w.d, actor, %{question: question, areas: [area]}, %{record: false})
    Enum.map(r.results, & &1.id)
  end

  describe "an open destination applies the move at once" do
    test "MV1 the claim keeps its id, text, source and state; area, owner and version change" do
      w = world()
      id = active_claim(w, area: "building-solutions", text: @wool)
      before = w.d.claims.get(w.d.scope, id)
      Clock.advance_days(w.env, 1)

      assert {:ok, %{status: :moved, claim_id: ^id, from: "building-solutions", to: "projects"}} =
               move(w, "marta", id, "projects")

      moved = w.d.claims.get(w.d.scope, id)
      assert %{area: "projects", owner: "role:partner", state: :active} = moved
      assert moved.version == before.version + 1
      assert moved.text == before.text and moved.source == before.source
      assert moved.valid_until == before.valid_until and moved.tags == before.tags

      # the history is the same claim's: the move is in it and the old version is still readable
      {:ok, %{entries: entries}} = History.run(w.d, "marta", %{id: id})
      assert Enum.any?(entries, &(&1.type == "ClaimMoved"))
      assert w.d.claims.get_at(w.d.scope, id, before.valid_from).area == "building-solutions"
    end

    test "MV1 nothing becomes suspect: its links and dependents stay as they were" do
      w = world()
      base = active_claim(w, area: "building-solutions", text: @wool)

      user =
        active_claim(w, area: "building-solutions", text: "Facade quotes assume 8 cm of wool.")

      {:ok, _} =
        Link.run(w.d, "ana", %{request_id: req(), from: user, to: base, type: :depends_on})

      {:ok, %{status: :moved}} = move(w, "marta", base, "projects")

      assert w.d.claims.get(w.d.scope, user).state == :active
      assert w.d.claims.get(w.d.scope, base).state == :active
      assert w.d.graph.exists?(w.d.scope, %{from: user, to: base, type: :depends_on})
    end

    test "MV4 search finds it in the destination, not in the source, with the same id" do
      w = world()
      id = active_claim(w, area: "building-solutions", text: @wool)
      assert found(w, "marta", @wool, "building-solutions") == [id]

      {:ok, _} = move(w, "marta", id, "projects")

      assert found(w, "marta", @wool, "projects") == [id]
      assert found(w, "marta", @wool, "building-solutions") == []
      {:ok, all} = Search.run(w.d, "marta", %{question: @wool}, %{record: false})
      assert [%{id: ^id, area: "projects"} | _] = all.results
    end
  end

  describe "a reviewed destination queues a proposal for its owner" do
    test "MV3 it waits for the owner, who approves it and the claim moves" do
      w = world()
      id = active_claim(w, area: "projects", text: @wool)

      assert {:ok,
              %{
                status: :queued,
                claim_id: ^id,
                proposal_id: proposal,
                queued_for: "role:site-manager"
              }} =
               move(w, "marta", id, "building-solutions")

      # nothing moved yet
      assert w.d.claims.get(w.d.scope, id).area == "projects"
      assert found(w, "marta", @wool, "projects") == [id]

      # the owner sees what it is and where it comes from
      {:ok, %{review: %{proposals: [item]}}} = Explore.run(w.d, "ana", %{mode: :to_review})

      assert %{id: ^proposal, kind: :move, moves_from: "projects", area: "building-solutions"} =
               item

      {:ok, _} = Decide.run(w.d, "ana", %{request_id: req(), ids: [proposal], action: :approve})

      assert %{area: "building-solutions", owner: "role:site-manager"} =
               w.d.claims.get(w.d.scope, id)

      assert found(w, "ana", @wool, "building-solutions") == [id]
      assert found(w, "ana", @wool, "projects") == []
      # the proposal is consumed, not left as a claim of its own
      assert %{state: :archived, merged_into: ^id} = w.d.claims.get(w.d.scope, proposal)
    end

    test "MV3 rejecting it leaves the claim where it is" do
      w = world()
      id = active_claim(w, area: "projects", text: @wool)
      {:ok, %{proposal_id: proposal}} = move(w, "marta", id, "building-solutions")

      {:ok, _} =
        Decide.run(w.d, "ana", %{
          request_id: req(),
          ids: [proposal],
          action: :reject,
          reason: "Not ours"
        })

      assert %{area: "projects", version: 1} = w.d.claims.get(w.d.scope, id)
      assert found(w, "marta", @wool, "projects") == [id]
    end

    test "MV3 only the owner of the destination decides" do
      w = world()
      id = active_claim(w, area: "projects", text: @wool)
      {:ok, %{proposal_id: proposal}} = move(w, "pedro", id, "building-solutions")

      {:ok, %{results: [result]}} =
        Decide.run(w.d, "pedro", %{request_id: req(), ids: [proposal], action: :approve})

      refute result.ok
      assert w.d.claims.get(w.d.scope, id).area == "projects"
    end
  end

  describe "who can ask, and what can be moved" do
    test "MV2 a destination the actor cannot see does not exist, and neither does a claim" do
      areas =
        Enum.map(areas(), fn
          %{id: "projects"} = a -> %{a | policy: %{a.policy | default_visibility: "role:partner"}}
          a -> a
        end)

      w = world(areas: areas)
      id = active_claim(w, area: "building-solutions", text: @wool)
      hidden = active_claim(w, area: "projects", text: "Client budgets are confidential.")

      assert {:error, %{code: :area_not_found}} = move(w, "pedro", id, "projects")
      assert {:error, %{code: :area_not_found}} = move(w, "pedro", id, "nowhere")
      assert {:error, %{code: :not_found}} = move(w, "pedro", hidden, "building-solutions")
      assert {:error, %{code: :not_found}} = move(w, "pedro", "claim_nope", "building-solutions")
      assert w.d.claims.get(w.d.scope, id).area == "building-solutions"
    end

    test "MV2 leaving a protected area is for its owner" do
      w = world()

      norm =
        active_claim(w, area: "regulations", text: "CTE DB-HE: transmittance in zone B is 0.41.")

      assert {:error, %{code: :forbidden}} = move(w, "pedro", norm, "projects")
      assert {:ok, %{status: :moved, to: "projects"}} = move(w, "luis", norm, "projects")
    end

    test "MV2 not to the same area, not without a reason, not a claim that is not standing" do
      w = world()
      id = active_claim(w, area: "building-solutions", text: @wool)

      assert {:error, %{code: :invalid_input}} = move(w, "marta", id, "building-solutions")
      assert {:error, %{code: :reason_required}} = move(w, "marta", id, "projects", "  ")

      {:ok, _} =
        Dispute.run(w.d, "pedro", %{request_id: req(), id: id, type: :doubtful, reason: "6 cm."})

      assert {:error, %{code: :invalid_transition}} = move(w, "marta", id, "projects")
    end

    test "MV1 the same request answers the same" do
      w = world()
      id = active_claim(w, area: "building-solutions", text: @wool)
      cmd = %{request_id: req(), id: id, area: "projects", reason: "Same project."}
      {:ok, first} = MoveClaim.run(w.d, "marta", cmd)
      {:ok, again} = MoveClaim.run(w.d, "marta", cmd)
      assert first == again
      assert w.d.claims.get(w.d.scope, id).version == 2
    end
  end

  describe "subscribers of both areas hear of it" do
    test "MV5 ClaimMoved reaches who follows the area it left and who follows the one it joined" do
      w = world()
      id = active_claim(w, area: "building-solutions", text: @wool)

      for {who, area} <- [{"pedro", "building-solutions"}, {"luis", "projects"}] do
        {:ok, _} =
          Subscribe.run(w.d, who, %{
            request_id: req(),
            target: %{area: area},
            events: [:change],
            until: @until
          })
      end

      {:ok, %{status: :moved}} = move(w, "marta", id, "projects")

      summaries = fn who ->
        w |> delivered(who) |> Enum.flat_map(fn n -> Enum.map(n.notice.items, & &1.summary) end)
      end

      # who follows the area it left, who follows the one it joined
      assert Enum.any?(
               summaries.("pedro"),
               &(&1 =~ id and &1 =~ "moved out of building-solutions")
             )

      assert Enum.any?(summaries.("luis"), &(&1 =~ id and &1 =~ "ClaimMoved"))
    end
  end
end
