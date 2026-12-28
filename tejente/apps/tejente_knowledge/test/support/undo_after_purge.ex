defmodule Tejente.Knowledge.Test.UndoAfterPurge do
  @moduledoc """
  A history with events of deleted claims (SPRINT-141): a claim with a new version, a dispute and a cleared
  suspicion hangs only on an entity that is deleted, while an unrelated claim is archived. Returns the id of
  that one, to be undone.
  """
  import ExUnit.Assertions
  import Tejente.Knowledge.Test.Fixture, only: [req: 0, claim: 2]

  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Entities.Application.{Create, DeclareType, Delete}
  alias Tejente.Knowledge.Entities.Application.Link, as: Hang
  alias Tejente.Knowledge.Graph.Application.Link
  alias Tejente.Knowledge.Test.DryRunWorld, as: World

  def build(w) do
    [gone, base] =
      for name <- ~w(gate fence),
          do: World.claim_in(w, "building-solutions", "The #{name} is checked yearly.")

    unrelated = World.claim_in(w, "building-solutions", "Roofs are built with a double membrane.")

    cmd = %{request_id: req(), from: gone, to: base, type: :depends_on}
    {:ok, _} = Link.run(w.d, "ana", cmd)

    new_version(w, base)
    decide!(w, %{ids: [base], action: :renew})
    new_version(w, gone)
    dispute = World.dispute(w, "pedro", id: gone, type: :doubtful)
    decide!(w, %{ids: [dispute], action: :approve})
    delete_with_entity(w, gone, unrelated)
    unrelated
  end

  # `unrelated` is archived, and then `gone` goes with the entity it hangs on
  defp delete_with_entity(w, gone, unrelated) do
    type = %{request_id: req(), area: "projects", name: "cliente", kind: :generic}
    {:ok, _} = DeclareType.run(w.d, "marta", type)
    entity = %{request_id: req(), area: "projects", type: "cliente", name: "Residencial Norte"}
    {:ok, %{entity_id: id}} = Create.run(w.d, "marta", entity)
    {:ok, _} = Hang.run(w.d, "marta", %{request_id: req(), id: id, target: gone})

    decide!(w, %{ids: [unrelated], action: :archive})
    cmd = %{request_id: req(), id: id, reason: "the data subject asked for it"}
    {:ok, %{deleted: %{claims: [^gone]}}} = Delete.run(w.d, "marta", cmd, %{})
    assert claim(w, gone) == nil

    purged =
      w.d.scope
      |> w.d.events.read(%{stream: "claim:#{gone}"})
      |> Enum.filter(&(&1.data == %{purged: true}))
      |> Enum.map(& &1.type)

    for type <- ~w(LinkCreated VersionApproved SuspicionCleared), do: assert(type in purged)
  end

  defp new_version(w, id) do
    text = "Revised: #{id}."
    fields = [area: "building-solutions", type: :change, about: id, text: text]
    decide!(w, %{ids: [World.propose(w, "pedro", fields)], action: :approve})
  end

  defp decide!(w, cmd) do
    cmd = Map.merge(%{request_id: req(), reason: "Because."}, cmd)
    assert {:ok, %{results: [%{ok: true}]}} = Decide.run(w.d, "ana", cmd)
  end
end
