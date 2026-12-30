defmodule Tejente.Knowledge.Pointers.Application.Support do
  @moduledoc false
  # What the use cases of pointers share (ADR-061): who sees a pointer (its area, its destination and, until it is
  # public, being its author or who can approve), the destination and what it needs, the checks of what a person
  # writes that the domain does not know, and the shape a pointer and its revisions are shown in.
  alias Tejente.Knowledge.Entities.Domain.Entity
  alias Tejente.Knowledge.Pointers.Application.Links
  alias Tejente.Knowledge.Pointers.Domain.{AnswerInstruction, Pointer, PointerRevision}
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Skills.Domain.Skill

  @instruction_fields PointerRevision.fields()

  @doc "The instruction fields a command may carry, as the domain takes them."
  def instruction_fields, do: @instruction_fields

  @doc "The area when the actor sees it; the same `area_not_found` for a missing area and a hidden one."
  def area!(%Deps{} = d, actor, id) do
    if !id or !Context.can_see_area?(d, actor, id),
      do: Context.fail!(:area_not_found, "Area #{id} not found")

    Context.must_area(d, id)
  end

  @doc "Whether the actor may approve in the area: the owner, or a delegate with that action."
  def approver?(%Deps{} = d, actor, area),
    do: d.access.can_decide?(d.scope, actor, area, "approve")

  @doc """
  Only the owner of the area of a pointer (or a delegate with `approve`) retires it and decides what hangs on it
  (PT17, PT23): `what` completes the refusal. Called once the actor is known to see the pointer and the rest.
  """
  def owner!(%Deps{} = d, actor, area_id, what) do
    if not approver?(d, actor, area_id),
      do:
        Context.fail!(
          :forbidden,
          "Only the owner of area #{area_id} #{what}; ask the owner"
        )

    :ok
  end

  @doc "Who sees a pointer that is not public yet: its author and who can approve in its area."
  def reviewer?(%Deps{} = d, actor, %{proposer: _} = pointer),
    do: pointer.proposer == actor.id or approver?(d, actor, pointer.area)

  @doc "Who sees a revision that is not approved yet: its author and who can approve in its area."
  def revision_reviewer?(%Deps{} = d, actor, %PointerRevision{} = revision),
    do: revision.author == actor.id or approver?(d, actor, revision.area)

  @doc """
  The entity the pointer points at, when the actor sees it; `nil` for a missing one and a hidden one alike.
  A pointer whose destination the actor does not see does not exist for them (PT9).
  """
  def destination(%Deps{} = d, actor, id, reader) do
    with %Entity{} = entity <- id && d.entities.get(reader, id),
         true <- Context.can_see_area?(d, actor, entity.area) do
      entity
    else
      _ -> nil
    end
  end

  @doc "The destination of a new pointer: an entity the actor sees, that is not a redirection."
  def destination!(%Deps{} = d, actor, id, reader) do
    case destination(d, actor, id, reader) do
      nil ->
        Context.fail!(:not_found, "Entity #{id} not found")

      %Entity{merged_into: nil} = entity ->
        entity

      %Entity{} = entity ->
        Context.fail!(
          :entity_merged,
          "Entity #{entity.id} was merged into #{entity.merged_into}: point at that one"
        )
    end
  end

  @doc "What the instructions of a pointer to this entity need (`PointerRevision.profile/2`)."
  def profile(%Entity{} = entity),
    do: PointerRevision.profile(entity.kind, entity.person_kind || entity.document_kind)

  @doc """
  Whether the actor knows the pointer exists (PT9): they see its area and its destination and, until it is
  public, they are its author or can approve in the area.
  """
  def visible?(%Deps{} = d, actor, %Pointer{} = pointer, reader) do
    destination = pointer.destination && d.entities.get(reader, pointer.destination)
    visible_to?(d, actor, pointer, destination)
  end

  @doc "`visible?/4` with the destination already read (nil when there is none)."
  def visible_to?(%Deps{} = d, actor, %Pointer{} = pointer, destination),
    do: visible_at?(d, actor, pointer, match?(%Entity{}, destination) && destination.area)

  @doc """
  `visible?/4` of a pointer or a `PointerRow` whose destination is in `area` (nil or false when there is no
  destination).
  """
  def visible_at?(%Deps{} = d, actor, %{area: _, proposer: _} = pointer, destination_area) do
    Context.can_see_area?(d, actor, pointer.area) and
      is_binary(destination_area) and Context.can_see_area?(d, actor, destination_area) and
      (Pointer.public?(pointer) or reviewer?(d, actor, pointer))
  end

  @doc "The pointer, if the actor knows it exists; `not_found` for a missing one and a hidden one alike."
  def visible!(%Deps{} = d, actor, id, reader) do
    with %Pointer{} = pointer <- id && d.pointers.get(reader, id),
         true <- visible?(d, actor, pointer, reader) do
      pointer
    else
      _ -> Context.fail!(:not_found, "Pointer #{id} not found")
    end
  end

  @doc "A reference to a skill must name a skill the writer sees that is not archived, now (PT7)."
  def skill!(%Deps{}, _actor, nil), do: :ok

  def skill!(%Deps{} = d, actor, %{area: area, name: name}) do
    skill = Context.can_see_area?(d, actor, area) && d.skills.find(d.scope, area, name)

    cond do
      !skill ->
        Context.fail!(:not_found, "Skill #{area}/#{name} not found")

      Skill.archived?(skill) ->
        Context.fail!(
          :skill_archived,
          "Skill #{area}/#{name} is archived: it is not offered. Its owner can reactivate it, or name another"
        )

      true ->
        :ok
    end
  end

  @doc "Refuses a text that carries what the area does not keep (PT8), saying which kind."
  def forbidden!(%Deps{} = d, area, texts) do
    found =
      d.forbidden.detect(
        texts |> List.flatten() |> Enum.reject(&is_nil/1) |> Enum.join("\n"),
        area.policy.forbidden_data
      )

    if found != [] do
      [f | _] = found

      Context.fail!(
        :forbidden_data,
        ~s|Forbidden data (#{f.rule}): "#{f.match}". Area #{area.id} does not keep it: take it out of the pointer|
      )
    end

    :ok
  end

  @doc "The instruction fields of a command, as given."
  def given(cmd), do: Map.take(cmd, @instruction_fields)

  # ── how a pointer and its revisions are shown ─────────────────────────────────────────────

  @doc """
  A pointer as the reader may see it: the owner is the area's now; `current` is the revision that rules (an
  approved one) and `pending` the one that waits, only for its author and for who can approve (PT4).
  """
  def view(%Deps{} = d, actor, %Pointer{} = pointer, revisions, opts \\ []) do
    area = d.areas.get(d.scope, pointer.area)
    current = PointerRevision.current(revisions)
    pending = PointerRevision.pending(revisions)
    health = health(d, pointer)

    base =
      Context.compact(%{
        id: pointer.id,
        area: pointer.area,
        owner: area && area.owner,
        name: pointer.name,
        description: pointer.description,
        destination: pointer.destination,
        state: pointer.state,
        author: pointer.proposer,
        created_at: pointer.created_at,
        updated_at: pointer.updated_at,
        decided_by: pointer.decided_by,
        decided_at: pointer.decided_at,
        reason: pointer.reason,
        last_verified_at: pointer.last_verified_at,
        verified_by: pointer.verified_by,
        health: health,
        broken_reason: pointer.broken_reason,
        broken_at: pointer.broken_at,
        status: if(health in [:broken, :stale], do: health),
        instruction: warning(d, pointer, health),
        current: offered(d, actor, pointer, health, current, opts),
        pending: pending_view(d, actor, pending)
      })

    if opts[:history],
      do: Map.put(base, :history, history(d, actor, pointer, revisions)),
      else: base
  end

  # A broken pointer offers no way to its data (PT31): the instructions that rule are read only by who decides
  # in the area, who has to mend them, and by the card of the screen.
  defp offered(_d, _actor, _pointer, _health, nil, _opts), do: nil

  defp offered(d, actor, pointer, :broken, current, opts) do
    if opts[:card] || approver?(d, actor, pointer.area), do: revision_view(current)
  end

  defp offered(_d, _actor, _pointer, _health, current, _opts), do: revision_view(current)

  @doc "The health of an active pointer now, with the days of the network (PT30); `nil` for the rest."
  def health(%Deps{} = d, %{health: _} = pointer),
    do: Pointer.health_at(pointer, Context.now(d), d.config.pointer_freshness_days)

  # What `get` adds to a pointer that is broken or stale (PT31).
  defp warning(d, pointer, :broken) do
    area = d.areas.get(d.scope, pointer.area)
    AnswerInstruction.broken(pointer.id, area && area.owner)
  end

  defp warning(d, pointer, :stale) do
    AnswerInstruction.stale(
      "The claim is the criterion, not the value.",
      pointer.id,
      d.config.pointer_freshness_days
    )
  end

  defp warning(_d, _pointer, _health), do: nil

  defp pending_view(_d, _actor, nil), do: nil

  defp pending_view(d, actor, pending),
    do: if(revision_reviewer?(d, actor, pending), do: revision_view(pending))

  # The entries that tell of a change that is not public are for who can approve and for who wrote that change
  # (PT4): the author of a pointer that waits sees the pointer, not the changes others propose to it.
  defp history(d, actor, pointer, revisions) do
    approver? = approver?(d, actor, pointer.area)
    authored = for r <- revisions, r.author == actor.id, into: MapSet.new(), do: r.id

    pointer.history
    |> Enum.filter(fn entry ->
      approver? or not Pointer.private_kind?(entry.kind) or
        MapSet.member?(authored, entry.detail[:revision_id])
    end)
    |> Enum.flat_map(&seen_entry(d, actor, &1))
  end

  # A claim or entity the reader cannot see leaves no trace in what they read, the history included (PT25).
  defp seen_entry(d, actor, %{kind: kind, detail: %{type: type, target: id}} = entry)
       when kind in [:linked, :unlinked],
       do: if(Links.seen?(d, actor, type, id, d.scope), do: [entry], else: [])

  defp seen_entry(d, actor, %{kind: :retired, detail: detail} = entry) do
    unlinked = Enum.filter(detail.unlinked, &Links.seen?(d, actor, &1.type, &1.id, d.scope))
    [%{entry | detail: %{detail | unlinked: unlinked}}]
  end

  defp seen_entry(d, actor, %{kind: kind, detail: detail} = entry)
       when kind in [:migrated, :migrated_claim] do
    if Enum.all?(Map.values(detail), &Links.seen?(d, actor, :claim, &1, d.scope)),
      do: [entry],
      else: []
  end

  defp seen_entry(_d, _actor, entry), do: [entry]

  @doc "A pointer in a list: no instructions."
  def summary(%Deps{} = d, %Pointer{} = pointer) do
    area = d.areas.get(d.scope, pointer.area)

    Context.compact(%{
      id: pointer.id,
      area: pointer.area,
      owner: area && area.owner,
      name: pointer.name,
      description: pointer.description,
      destination: pointer.destination,
      state: pointer.state,
      health: health(d, pointer)
    })
  end

  @doc "A revision as it is shown: what an agent follows, and which of it is personal data."
  def revision_view(%PointerRevision{} = r), do: PointerRevision.view(r)
end
