defmodule Tejente.Knowledge.Test.ClosingWorld do
  @moduledoc """
  A contradiction whose claims were archived or merged while it was open (SPRINT-152). `build/1` takes a
  world of `Fixture.setup(actors: actors())`: `target`, the disputed claim, `other`, the one against it,
  their dependents `below_target` and `below_other`, and `survivor`, in another area, to merge into.
  `boss` owns every area, so they decide and merge across them.
  """
  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Disputes.Application.Dispute
  alias Tejente.Knowledge.Entities.Application.{Create, DeclareType, Delete}
  alias Tejente.Knowledge.Entities.Application.Link, as: Hang
  alias Tejente.Knowledge.Graph.Application.Link
  alias Tejente.Knowledge.Shared.Domain.Area

  @sides [:disputed_archived, :other_archived, :both_archived, :disputed_merged]

  def cases, do: for(action <- [:approve, :archive], side <- @sides, do: {action, side})

  def actors do
    boss = %{
      id: "boss",
      kind: :person,
      roles: ["role:technical-architect", "role:site-manager", "role:partner"]
    }

    Tejente.Knowledge.Test.Fixture.actors() ++ [boss]
  end

  @doc "The areas of the fixture and two that no side of the dispute is in."
  def areas do
    far =
      for id <- ["notes", "survivors"],
          do: %Area{id: id, owner: "role:partner", policy: policy(level: :open)}

    Tejente.Knowledge.Test.Fixture.areas() ++ far
  end

  @doc """
  `build/1` over `areas/0`, with `far_survivor` in an area where nothing depends on anything and
  `far_below`, a dependent of the disputed claim, in another.
  """
  def build_far(w) do
    ids = build(w)
    far_survivor = active_claim(w, area: "survivors", text: "Every facade is filled with wool.")
    far_below = active_claim(w, area: "notes", text: "The notes repeat the 8 cm figure.")
    depend(w, far_below, ids.target)
    Map.merge(ids, %{far_survivor: far_survivor, far_below: far_below})
  end

  def build(w) do
    target = active_claim(w, area: "building-solutions", text: "The facade uses 8 cm of wool.")
    other = active_claim(w, area: "regulations", text: "Zone B asks for 10 cm of wool.")
    below_target = active_claim(w, area: "projects", text: "Ruzafa uses the 8 cm facade.")
    below_other = active_claim(w, area: "projects", text: "Turia follows the zone B figure.")
    survivor = active_claim(w, area: "regulations", text: "Ventilated facades carry wool.")
    depend(w, below_target, target)
    depend(w, below_other, other)

    {:ok, %{dispute_id: dispute}} =
      Dispute.run(w.d, "pedro", %{
        request_id: req(),
        id: target,
        against: other,
        type: :contradiction,
        reason: "They do not agree."
      })

    %{
      target: target,
      other: other,
      below_target: below_target,
      below_other: below_other,
      survivor: survivor,
      dispute: dispute
    }
  end

  @doc "Takes the sides of `side` out of the way while the dispute is open."
  def apply_side(w, ids, :disputed_archived), do: archive!(w, ids.target)
  def apply_side(w, ids, :other_archived), do: archive!(w, ids.other)

  def apply_side(w, ids, :both_archived) do
    archive!(w, ids.target)
    archive!(w, ids.other)
  end

  def apply_side(w, ids, :disputed_merged), do: merge!(w, ids.target, ids.survivor)

  def depend(w, from, to) do
    {:ok, _} = Link.run(w.d, "boss", %{request_id: req(), from: from, to: to, type: :depends_on})
  end

  def decide(w, id, action, extra \\ %{}) do
    cmd =
      Map.merge(%{request_id: req(), ids: [id], action: action, reason: "Looked at."}, extra)

    {:ok, %{results: [item]}} = Decide.run(w.d, "boss", cmd)
    item
  end

  def decide!(w, id, action, extra \\ %{}) do
    %{ok: true} = decide(w, id, action, extra)
  end

  @doc "Deletes the claim `id` with an entity that only it hangs on (EN22)."
  def delete!(w, id) do
    {:ok, _} =
      DeclareType.run(w.d, "boss", %{
        request_id: req(),
        area: "projects",
        name: "cliente",
        kind: :generic
      })

    {:ok, %{entity_id: entity}} =
      Create.run(w.d, "boss", %{
        request_id: req(),
        area: "projects",
        type: "cliente",
        name: "Residencial Benimaclet"
      })

    {:ok, _} = Hang.run(w.d, "boss", %{request_id: req(), id: entity, target: id})

    {:ok, %{deleted: %{claims: [^id]}}} =
      Delete.run(w.d, "boss", %{request_id: req(), id: entity, reason: "They asked for it."})
  end

  def archive!(w, id), do: decide!(w, id, :archive)
  def merge!(w, id, into), do: decide!(w, id, :merge, %{merge_into: into})
end
