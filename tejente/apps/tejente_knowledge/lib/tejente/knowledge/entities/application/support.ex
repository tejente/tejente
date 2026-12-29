defmodule Tejente.Knowledge.Entities.Application.Support do
  @moduledoc false
  # What the use cases of entities share (ADR-060): who sees an entity and who owns the area, the types an
  # area declares, the checks of what a person writes that the domain does not know, and how an entity is shown.
  alias Tejente.Knowledge.Documents.Application.Source
  alias Tejente.Knowledge.Entities.Domain.{Entity, EntityTombstone, EntityType}
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}

  @type_fields ~w(person_kind member_id document_kind document_id)a
  # of earlier releases (ADR-144): stored, and neither taken nor shown
  @connection [:webhook_url, :trusted]

  @doc "EN6: a call that carries an address or a trust, whatever its value, is refused: nothing is read for it."
  def no_connection!(cmd) do
    if Enum.any?(@connection, &Map.has_key?(cmd, &1)),
      do:
        Context.fail!(
          :invalid_input,
          "webhookUrl and trusted are not fields of an entity: an administrator of the network sets the connection of a system in Settings > External systems"
        )

    :ok
  end

  @doc "Whether the actor sees an entity that was already read."
  def sees?(%Deps{} = d, actor, %Entity{area: area}), do: Context.can_see_area?(d, actor, area)

  @doc "The entity, if the actor sees its area; `not_found` for a missing one and a hidden one alike (EN9)."
  def visible!(%Deps{} = d, actor, id, reader) do
    with %Entity{} = entity <- id && d.entities.get(reader, id),
         true <- sees?(d, actor, entity) do
      entity
    else
      _ -> missing!(d, actor, id, reader)
    end
  end

  # A deleted entity is `gone`, with its tombstone, for whoever sees its area; for anybody else, and for an id
  # that never existed, it is the same `not_found`.
  defp missing!(d, actor, id, reader) do
    case id && d.entities.get_tombstone(reader, id) do
      %EntityTombstone{} = tombstone ->
        if Context.can_see_area?(d, actor, tombstone.area),
          do:
            Context.fail!(
              :gone,
              "Entity #{id} was deleted (#{tombstone.at}): nothing of it is kept but this record",
              %{tombstone: EntityTombstone.view(tombstone)}
            )

      _ ->
        :ok
    end

    Context.fail!(:not_found, "Entity #{id} not found")
  end

  @doc """
  The entity the id leads to, following the redirection of a merged one: `{entity, redirected_from}`, where the
  second is the id asked when it led to another entity and `nil` otherwise. Hidden or missing: `not_found`.
  """
  def current!(%Deps{} = d, actor, id, reader) do
    entity = visible!(d, actor, id, reader)

    if Entity.merged?(entity),
      do: {visible!(d, actor, entity.merged_into, reader), entity.id},
      else: {entity, nil}
  end

  @doc "An entity that was merged is a redirection: it is not changed, it says where to go."
  def live!(%Entity{merged_into: nil} = entity), do: entity

  def live!(%Entity{} = entity),
    do:
      Context.fail!(
        :entity_merged,
        "Entity #{entity.id} was merged into #{entity.merged_into}: use that one"
      )

  @doc "The entities of the area and type that are, deterministically, like the names given: at most 3 (a warning)."
  def similar(%Deps{} = d, area, type, texts, except \\ nil) do
    d.entities.list(d.scope, %{areas: [area], type: type})
    |> Enum.reject(&(Entity.merged?(&1) or &1.id == except))
    |> Enum.filter(&Entity.similar?(&1, texts))
    |> Enum.take(3)
    |> Enum.map(&Map.take(view(&1), [:id, :name, :aliases, :external_id, :type, :area]))
  end

  @doc "The area when the actor sees it; the same `area_not_found` for a missing area and a hidden one."
  def area!(%Deps{} = d, actor, id) do
    if !id or !Context.can_see_area?(d, actor, id),
      do: Context.fail!(:area_not_found, "Area #{id} not found")

    Context.must_area(d, id)
  end

  @doc "Whether the actor owns the area (or is delegated to approve there): the right to declare types."
  def owner?(%Deps{} = d, actor, area), do: d.access.can_decide?(d.scope, actor, area, "approve")

  def require_owner!(%Deps{} = d, actor, area) do
    if owner?(d, actor, area),
      do: :ok,
      else:
        Context.fail!(
          :forbidden,
          "Only the owner of area #{area} declares and retires its entity types; ask the owner"
        )
  end

  @doc "The type the area declared, or an error that says who declares it."
  def type!(%Deps{} = d, area_id, name, reader) do
    case name && d.entities.get_type(reader, area_id, to_string(name)) do
      %EntityType{} = type ->
        type

      _ ->
        Context.fail!(
          :unknown_type,
          ~s|Type "#{name}" is not declared in area #{area_id}: the owner of the area declares it with entity types, op declare|
        )
    end
  end

  @doc "Refuses a text that carries what the area does not keep (EN7), saying which kind."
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
        ~s|Forbidden data (#{f.rule}): "#{f.match}". Area #{area.id} does not keep it: take it out of the entity|
      )
    end

    :ok
  end

  @doc "Another entity of the area and type with the same external identifier is a duplicate (EN4)."
  def unique!(%Deps{}, _reader, _area, _type, nil, _id), do: :ok

  def unique!(%Deps{} = d, reader, area, type, external_id, own_id) do
    case d.entities.find_by_external_id(reader, area, type, external_id) do
      %Entity{id: id} when id != own_id ->
        Context.fail!(
          :duplicate_external_id,
          ~s(external_id "#{external_id}" already identifies another #{type} in area #{area}: #{id})
        )

      _ ->
        :ok
    end
  end

  @doc "The responsible, when there is one, is a member of the network."
  def responsible!(%Deps{}, nil), do: :ok
  def responsible!(%Deps{}, ""), do: :ok

  def responsible!(%Deps{} = d, id) do
    if is_nil(Context.resolve(d, to_string(id))),
      do: Context.fail!(:unknown_member, "responsible #{id} is not a member of this network"),
      else: :ok
  end

  @doc "What the entity points at exists: a member for a person, a document the actor can read for a custody one."
  def targets!(%Deps{} = d, actor, fields) do
    if fields[:member_id] && is_nil(Context.resolve(d, fields.member_id)),
      do:
        Context.fail!(
          :unknown_member,
          "member_id #{fields.member_id} is not a member of this network"
        )

    if fields[:document_id] && !Source.readable?(d, actor, fields.document_id),
      do: Context.fail!(:document_not_found, "document_id #{fields.document_id} not found")

    :ok
  end

  @doc "The fields of a kind that came in the command, as the domain takes them."
  def class_fields(cmd), do: Map.take(cmd, @type_fields)

  @doc "An entity as the reader may see it."
  def view(%Entity{} = entity, opts \\ []) do
    base =
      %{
        id: entity.id,
        area: entity.area,
        type: entity.type,
        kind: entity.kind,
        name: entity.name,
        aliases: entity.aliases,
        external_id: entity.external_id,
        responsible: entity.responsible,
        author: entity.author,
        created_at: entity.created_at,
        updated_at: entity.updated_at
      }
      |> put_kind(entity)

    if opts[:history],
      do: Map.put(base, :history, Enum.map(entity.history, &without_connection/1)),
      else: base
  end

  # An entry of an earlier release says who, when and why, and nothing of the address or the trust.
  defp without_connection(%{detail: detail} = entry) do
    detail =
      detail
      |> Map.delete(:trust_revoked)
      |> replace(:fields, &(&1 -- @connection))
      |> replace(:changes, &Map.drop(&1, @connection))

    %{entry | detail: detail}
  end

  defp replace(map, key, fun) when is_map_key(map, key), do: Map.update!(map, key, fun)
  defp replace(map, _key, _fun), do: map

  defp put_kind(base, %Entity{kind: :person} = e),
    do: Map.merge(base, %{person_kind: e.person_kind, member_id: e.member_id})

  defp put_kind(base, %Entity{kind: :document} = e),
    do: Map.merge(base, %{document_kind: e.document_kind, document_id: e.document_id})

  defp put_kind(base, _entity), do: base

  @doc "A type as the reader sees it, with how many entities have it when it is known."
  def type_view(%EntityType{} = type, count \\ nil) do
    base = %{
      area: type.area,
      name: type.name,
      kind: type.kind,
      description: type.description,
      declared_by: type.declared_by,
      declared_at: type.declared_at
    }

    if count, do: Map.put(base, :entities, count), else: base
  end
end
