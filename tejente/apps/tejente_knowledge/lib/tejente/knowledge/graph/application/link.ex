defmodule Tejente.Knowledge.Graph.Application.Link do
  @moduledoc """
  link: declare that a claim (or an external node such as a project) depends on
  a claim. Builds the graph that cascades and `trace`
  use. No cycles in `depends_on` (invariant 8). If the target is not clean, the
  source inherits its causes immediately (ADR-008).

  `cmd` (snake_case): `request_id`, `from` (a claim id, or an
  external node `"kind:id"` such as `"project:benimaclet"`), `to` (a claim id)
  and `type` (`:depends_on | :uses | :applies`).

  Returns `{:ok, %{created, inherited}}` (`inherited`: the causes the source
  claim inherited from the target), or `{:error, %DomainError{}}`.

  An external node `"kind:id"` may be an entity (SPRINT-022): when `kind` is the name of the type of exactly
  one entity the actor sees and `id` is its external identifier or one of its aliases, the claim is also
  hung on that entity (`entity_links`) and the answer says so in `entity`; with several matches nothing is
  associated and `ambiguous_entities` lists them, without choosing; with none it behaves as always.
  `opts`: `entities: false` leaves entities out altogether (the caller may not write them).
  """
  alias Tejente.Knowledge.Entities.Application.Nodes
  alias Tejente.Knowledge.Entities.Domain.Entity
  alias Tejente.Knowledge.Shared.Application.{Cascade, Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.{DomainError, TargetKind}

  @linkable [:depends_on, :uses, :applies]
  @external_node ~r/^[a-z][a-z_-]*:[^\s]+$/

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, opts \\ %{}),
    do: Context.run(fn -> link(d, actor_id, cmd, opts) end)

  defp link(d, actor_id, cmd, opts) do
    key = Context.idempotency_key("link", cmd.request_id)

    case d.idempotency.get(d.scope, key) do
      nil -> link_new(d, actor_id, cmd, key, opts)
      previous -> previous
    end
  end

  defp link_new(d, actor_id, cmd, key, opts) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    {from, to} = check!(d, actor, cmd)
    node = entities_of(d, actor, cmd, from, opts)
    ctx = Context.new(d, actor)
    edge = %{from: cmd.from, to: cmd.to, type: cmd.type}
    depends_on = cmd.type == :depends_on
    area = if from, do: from.area, else: to.area
    # RP15: an edge is written directly, with no review
    :ok = Context.require_level!(d, actor, area, :write)

    Cascade.with_lock(
      d,
      area,
      from && from.id,
      fn tx, locked ->
        # Checked inside the lock: an opposite link may have been written meanwhile (ADR-017).
        if depends_on and d.graph.has_path?(tx, cmd.to, cmd.from, [:depends_on]),
          do:
            Context.fail!(
              :cycle,
              "#{cmd.to} already depends on #{cmd.from}: the link would create a cycle"
            )

        res =
          if d.graph.exists?(tx, edge),
            do: %{created: false, inherited: []},
            else: create(d, tx, locked, ctx, edge, from, area)

        res = associate(res, d, tx, ctx, node, to)
        :ok = d.idempotency.save(tx, key, res)
        res
      end,
      Enum.uniq(
        if(depends_on, do: [to.area, Context.graph_lock()], else: [to.area]) ++ entity_areas(node)
      )
    )
  end

  # The entities an external node may be (SPRINT-022); a claim as source has none.
  defp entities_of(_d, _actor, _cmd, from, _opts) when not is_nil(from), do: :none
  defp entities_of(_d, _actor, _cmd, _from, %{entities: false}), do: :none

  # hanging the claim on the entity writes in the entity's area: without `write` there it is left alone
  defp entities_of(d, actor, cmd, nil, _opts) do
    case Nodes.for_node(d, actor, cmd.from) do
      {:one, entity} = found ->
        if Context.level?(d, actor, entity.area, :write), do: found, else: :none

      other ->
        other
    end
  end

  defp entity_areas({:one, entity}), do: [entity.area]
  defp entity_areas(_node), do: []

  # Hangs the claim on the entity the node is, inside the lock of the entity's area; says so, or says it is ambiguous.
  defp associate(res, _d, _tx, _ctx, :none, _to), do: res

  defp associate(res, _d, _tx, _ctx, {:many, entities}, _to) do
    Map.merge(res, %{
      ambiguous_entities: Enum.map(entities, &Map.take(&1, [:id, :name, :type, :area])),
      entity_notice:
        "The node matches #{length(entities)} entities and none was chosen: " <>
          "link the claim to the right one with entity link."
    })
  end

  defp associate(res, d, tx, ctx, {:one, found}, to) do
    entity = current(d, tx, found)

    added? = d.entities.add_link(tx, entity.id, :claim, to.id) == :added

    if added? do
      by = %{by: ctx.actor.id, at: Context.now(d)}
      detail = %{type: :claim, target: to.id, via: "link"}
      :ok = d.entities.save(tx, Entity.record(entity, :linked, detail, by))

      Context.emit(ctx, tx, "EntityLinked", "entity:#{entity.id}", entity.area, %{
        type: :claim,
        target: to.id
      })
    end

    Map.put(res, :entity, %{
      id: entity.id,
      name: entity.name,
      type: entity.type,
      area: entity.area,
      linked: added?,
      notice: "The node is the entity #{entity.id}: the claim #{to.id} hangs on it."
    })
  end

  # Read again under the lock: it may have been merged into another since it was found.
  defp current(d, tx, %{id: id}) do
    entity = d.entities.get(tx, id)
    if Entity.merged?(entity), do: d.entities.get(tx, entity.merged_into), else: entity
  end

  defp create(d, tx, locked, ctx, edge, from, area) do
    :ok = d.graph.add(tx, edge)
    stream = if from, do: "claim:#{from.id}", else: "node:#{edge.from}"
    Context.emit(ctx, tx, "LinkCreated", stream, area, edge)
    # Only links that cascades follow can carry causes; otherwise they could never be cleared.
    carries = edge.type in [:depends_on, :uses]

    inherited =
      if from && carries,
        do: Cascade.inherit(d, tx, ctx, from.id, Context.must_claim(d, edge.to, tx), locked),
        else: []

    %{created: true, inherited: inherited}
  end

  @doc """
  What a link needs before it can be written: its type, both ends visible to `actor` and in a state
  that allows it. Returns `{from, to}` (`from` is `nil` for an external node) or raises the
  `DomainError`. `LinkPreview` asks the same question without writing.
  """
  def check!(d, actor, cmd) do
    if cmd.type not in @linkable do
      message =
        cond do
          is_nil(cmd.type) ->
            "link needs type: depends_on, uses or applies"

          cmd.type == :translates ->
            ~s(Translations are linked by propose with type "translation")

          true ->
            "link type #{cmd.type} is not one of depends_on, uses or applies"
        end

      Context.fail!(:invalid_type, message)
    end

    if cmd.from == cmd.to, do: Context.fail!(:invalid_link, "A node cannot depend on itself")

    to = visible(d, actor, cmd.to)

    if to.state == :archived and to.merged_into,
      do:
        Context.fail!(
          :archived,
          "Claim #{to.id} was merged into #{to.merged_into}; link to that one"
        )

    if to.state in [:proposed, :rejected, :archived],
      do: Context.fail!(:invalid_target, "Cannot depend on a #{to.state} claim")

    {validate_from(d, actor, cmd.from), to}
  end

  defp validate_from(d, actor, from_id) do
    cond do
      TargetKind.kind_of(from_id) == :claim ->
        from = visible(d, actor, from_id)

        if from.state in [:rejected, :archived],
          do: Context.fail!(:invalid_source, "A #{from.state} claim cannot depend on anything")

        from

      Regex.match?(@external_node, from_id) ->
        nil

      true ->
        Context.fail!(
          :invalid_node,
          ~s("#{from_id}" is neither a claim id nor an external node "kind:id")
        )
    end
  end

  defp visible(d, actor, id) do
    c = d.claims.get(d.scope, id)

    if c && Context.can_see?(d, actor, c),
      do: c,
      else: Context.fail!(:not_found, "Claim #{id} not found")
  end

  @doc "Causes `to` passes on to what depends on it (see `Cascade.causes_of/3`)."
  defdelegate causes_of(d, to, reader), to: Cascade
end
