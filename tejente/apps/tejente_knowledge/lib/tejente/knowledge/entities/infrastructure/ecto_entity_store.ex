defmodule Tejente.Knowledge.Entities.Infrastructure.EctoEntityStore do
  @moduledoc """
  Entities and types: the object in `data`, the area, the type and the external identifier beside it to
  filter. The identifier is unique per area and type by a partial index: the use case checks it under the
  area lock, this is the net.
  """
  @behaviour Tejente.Knowledge.Entities.Domain.EntityStore

  alias Tejente.Knowledge.Entities.Domain.{Entity, EntityType}
  alias Tejente.Knowledge.Shared.Infrastructure.{Codec, Sql}

  @impl true
  def get(reader, id) do
    case Sql.objects(
           "SELECT data FROM knowledge.entities WHERE network_id = $1 AND id = $2" <>
             Sql.for_update(reader),
           [Sql.network(reader), id]
         ) do
      [entity] -> entity
      [] -> nil
    end
  end

  @impl true
  def get_many(_reader, []), do: []

  def get_many(reader, ids) do
    Sql.objects(
      "SELECT data FROM knowledge.entities WHERE network_id = $1 AND id = ANY($2)" <>
        Sql.for_update(reader),
      [Sql.network(reader), ids]
    )
  end

  @impl true
  def areas_of(_reader, []), do: %{}

  def areas_of(reader, ids) do
    "SELECT id, area FROM knowledge.entities WHERE network_id = $1 AND id = ANY($2)"
    |> Sql.rows([Sql.network(reader), ids])
    |> Map.new(fn [id, area] -> {id, area} end)
  end

  @impl true
  def find_by_external_id(reader, area, type, external_id) do
    case Sql.objects(
           """
           SELECT data FROM knowledge.entities
           WHERE network_id = $1 AND area = $2 AND type = $3 AND external_id = $4
           """ <> Sql.for_update(reader),
           [Sql.network(reader), area, type, external_id]
         ) do
      [entity] -> entity
      [] -> nil
    end
  end

  @impl true
  def list(reader, f) do
    Sql.objects(
      """
      SELECT data FROM knowledge.entities
      WHERE network_id = $1
        AND ($2::text[] IS NULL OR area = ANY($2))
        AND ($3::text IS NULL OR type = $3)
      ORDER BY seq
      """ <> Sql.for_update(reader),
      [Sql.network(reader), f[:areas], f[:type]]
    )
  end

  @impl true
  def count_of_type(reader, area, type) do
    [[count]] =
      Sql.rows(
        "SELECT count(*) FROM knowledge.entities WHERE network_id = $1 AND area = $2 AND type = $3",
        [Sql.network(reader), area, type]
      )

    count
  end

  @impl true
  def save(tx, entity) do
    Sql.run(
      """
      INSERT INTO knowledge.entities (network_id, id, area, type, external_id, data)
      VALUES ($1, $2, $3, $4, $5, $6)
      ON CONFLICT (network_id, id) DO UPDATE SET area = $3, type = $4, external_id = $5, data = $6
      """,
      [
        Sql.network(tx),
        entity.id,
        entity.area,
        entity.type,
        entity.external_id,
        Codec.encode(entity)
      ]
    )

    save_names(tx, entity)
    :ok
  end

  # The names the entity is called by, one row each (what `find_by_names` reads): rewritten with the entity.
  defp save_names(tx, entity) do
    network = Sql.network(tx)

    Sql.run("DELETE FROM knowledge.entity_names WHERE network_id = $1 AND entity_id = $2", [
      network,
      entity.id
    ])

    case Entity.names(entity) do
      [] ->
        :ok

      keys ->
        Sql.run(
          """
          INSERT INTO knowledge.entity_names (network_id, entity_id, key)
          SELECT $1, $2, unnest($3::text[])
          ON CONFLICT DO NOTHING
          """,
          [network, entity.id, keys]
        )

        :ok
    end
  end

  @impl true
  def find_by_names(_reader, []), do: []

  def find_by_names(reader, keys) do
    Sql.objects(
      """
      SELECT e.data FROM knowledge.entities e
      WHERE e.network_id = $1
        AND e.id IN (SELECT n.entity_id FROM knowledge.entity_names n WHERE n.network_id = $1 AND n.key = ANY($2))
      ORDER BY e.seq
      """ <> Sql.for_update(reader),
      [Sql.network(reader), keys]
    )
  end

  @impl true
  def links(reader, entity_id) do
    for [type, target_id] <-
          Sql.rows(
            """
            SELECT type, target_id FROM knowledge.entity_links
            WHERE network_id = $1 AND entity_id = $2 ORDER BY seq
            """,
            [Sql.network(reader), entity_id]
          ),
        do: %{type: String.to_existing_atom(type), target_id: target_id}
  end

  @impl true
  def add_link(tx, entity_id, type, target_id) do
    added =
      Sql.run(
        """
        INSERT INTO knowledge.entity_links (network_id, entity_id, type, target_id)
        VALUES ($1, $2, $3, $4) ON CONFLICT DO NOTHING
        """,
        [Sql.network(tx), entity_id, Atom.to_string(type), target_id]
      )

    if added == 1, do: :added, else: :exists
  end

  @impl true
  def remove_link(tx, entity_id, type, target_id) do
    removed =
      Sql.run(
        """
        DELETE FROM knowledge.entity_links
        WHERE network_id = $1 AND entity_id = $2 AND type = $3 AND target_id = $4
        """,
        [Sql.network(tx), entity_id, Atom.to_string(type), target_id]
      )

    if removed == 1, do: :removed, else: :missing
  end

  @impl true
  def remove_links(tx, entity_id) do
    Sql.run("DELETE FROM knowledge.entity_links WHERE network_id = $1 AND entity_id = $2", [
      Sql.network(tx),
      entity_id
    ])

    :ok
  end

  @impl true
  def get_type(reader, area, name) do
    case Sql.objects(
           """
           SELECT data FROM knowledge.entity_types
           WHERE network_id = $1 AND area = $2 AND key = $3
           """ <> Sql.for_update(reader),
           [Sql.network(reader), area, EntityType.key(name)]
         ) do
      [type] -> type
      [] -> nil
    end
  end

  @impl true
  def list_types(reader, f) do
    Sql.objects(
      """
      SELECT data FROM knowledge.entity_types
      WHERE network_id = $1 AND ($2::text[] IS NULL OR area = ANY($2))
      ORDER BY seq
      """ <> Sql.for_update(reader),
      [Sql.network(reader), f[:areas]]
    )
  end

  @impl true
  def save_type(tx, type) do
    Sql.run(
      """
      INSERT INTO knowledge.entity_types (network_id, area, key, data)
      VALUES ($1, $2, $3, $4)
      ON CONFLICT (network_id, area, key) DO UPDATE SET data = $4
      """,
      [Sql.network(tx), type.area, EntityType.key(type.name), Codec.encode(type)]
    )

    :ok
  end

  @impl true
  def delete_type(tx, area, name) do
    Sql.run(
      "DELETE FROM knowledge.entity_types WHERE network_id = $1 AND area = $2 AND key = $3",
      [Sql.network(tx), area, EntityType.key(name)]
    )

    :ok
  end

  @impl true
  def delete(tx, id) do
    network = Sql.network(tx)

    Sql.run("DELETE FROM knowledge.entity_names WHERE network_id = $1 AND entity_id = $2", [
      network,
      id
    ])

    Sql.run("DELETE FROM knowledge.entities WHERE network_id = $1 AND id = $2", [network, id])
    :ok
  end

  @impl true
  def entities_of(reader, type, target_id) do
    for [id] <-
          Sql.rows(
            """
            SELECT entity_id FROM knowledge.entity_links
            WHERE network_id = $1 AND type = $2 AND target_id = $3 ORDER BY seq
            """,
            [Sql.network(reader), Atom.to_string(type), target_id]
          ),
        do: id
  end

  @impl true
  def counts(reader, areas) do
    for [area, type, count] <-
          Sql.rows(
            """
            SELECT area, type, count(*) FROM knowledge.entities
            WHERE network_id = $1 AND ($2::text[] IS NULL OR area = ANY($2))
              AND data->'f'->>'merged_into' IS NULL
            GROUP BY 1, 2
            """,
            [Sql.network(reader), areas]
          )
          |> Enum.sort(),
        do: %{area: area, type: type, count: count}
  end

  @impl true
  def save_tombstone(tx, tombstone) do
    Sql.run(
      """
      INSERT INTO knowledge.entity_tombstones (network_id, id, area, data)
      VALUES ($1, $2, $3, $4)
      ON CONFLICT (network_id, id) DO NOTHING
      """,
      [Sql.network(tx), tombstone.id, tombstone.area, Codec.encode(tombstone)]
    )

    :ok
  end

  @impl true
  def get_tombstone(reader, id) do
    case Sql.objects(
           "SELECT data FROM knowledge.entity_tombstones WHERE network_id = $1 AND id = $2",
           [Sql.network(reader), id]
         ) do
      [tombstone] -> tombstone
      [] -> nil
    end
  end

  @impl true
  def list_tombstones(reader, areas) do
    Sql.objects(
      """
      SELECT data FROM knowledge.entity_tombstones
      WHERE network_id = $1 AND ($2::text[] IS NULL OR area = ANY($2))
      ORDER BY seq
      """,
      [Sql.network(reader), areas]
    )
  end
end
