defmodule Tejente.Knowledge.Pointers.Infrastructure.EctoPointerStore do
  @moduledoc "Pointers and revisions: the object in `data`, the area, state, destination and pointer beside it to filter."
  @behaviour Tejente.Knowledge.Pointers.Domain.PointerStore

  alias Tejente.Knowledge.Pointers.Domain.{PointerLink, PointerRow}
  alias Tejente.Knowledge.Shared.Infrastructure.{Codec, Sql}

  # The health (ADR-063) lives in its own columns, not in `data`: a release that does not know those fields
  # would fail to read an object that had them.
  @health [:health, :last_verified_at, :verified_by, :broken_reason, :broken_at, :episode]
  @hidden ~w(verified_by broken_reason broken_at episode)
  @columns "data, health, last_verified_at, verified_by, broken_reason, broken_at, health_episode"

  @impl true
  def get(reader, id) do
    case pointers(
           "SELECT #{@columns} FROM knowledge.pointers WHERE network_id = $1 AND id = $2" <>
             Sql.for_update(reader),
           [Sql.network(reader), id]
         ) do
      [pointer] -> pointer
      [] -> nil
    end
  end

  @impl true
  def get_many(_reader, []), do: []

  def get_many(reader, ids) do
    pointers(
      "SELECT #{@columns} FROM knowledge.pointers WHERE network_id = $1 AND id = ANY($2)" <>
        Sql.for_update(reader),
      [Sql.network(reader), ids]
    )
  end

  @impl true
  def list(_reader, %{destinations: []}), do: []

  def list(reader, f) do
    pointers(
      """
      SELECT #{@columns} FROM knowledge.pointers
      WHERE network_id = $1
        AND ($2::text[] IS NULL OR area = ANY($2))
        AND ($3::text[] IS NULL OR state = ANY($3))
        AND ($4::text[] IS NULL OR destination = ANY($4))
      ORDER BY seq
      """ <> Sql.for_update(reader),
      [Sql.network(reader), f[:areas], states(f[:states]), f[:destinations]]
    )
  end

  @impl true
  def list_rows(_reader, %{areas: []}), do: []

  def list_rows(reader, f) do
    rows =
      Sql.rows(
        """
        SELECT id, area, state, destination, data->'f'->>'proposer', data->'f'->>'name',
               data->'f'->>'description', health, last_verified_at, data->'f'->'decided_at',
               data->'f'->'created_at'
        FROM knowledge.pointers
        WHERE network_id = $1
          AND ($2::text[] IS NULL OR area = ANY($2))
          AND ($3::text[] IS NULL OR state = ANY($3))
        """,
        [Sql.network(reader), f[:areas], states(f[:states])]
      )

    for [id, area, state, destination, proposer, name, description, health | dates] <- rows do
      [verified, decided, created] = dates

      %PointerRow{
        id: id,
        area: area,
        state: String.to_existing_atom(state),
        destination: destination,
        proposer: proposer,
        name: name,
        description: description,
        health: health && health(health),
        last_verified_at: verified,
        decided_at: Codec.decode(decided),
        created_at: Codec.decode(created)
      }
    end
  end

  @impl true
  def save(tx, pointer) do
    data = pointer |> Codec.encode() |> Map.update!("f", &Map.drop(&1, @hidden))

    Sql.run(
      """
      INSERT INTO knowledge.pointers (network_id, id, area, state, destination, data, health,
        last_verified_at, verified_by, broken_reason, broken_at, health_episode)
      VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12)
      ON CONFLICT (network_id, id) DO UPDATE SET area = $3, state = $4, destination = $5, data = $6,
        health = $7, last_verified_at = $8, verified_by = $9, broken_reason = $10, broken_at = $11,
        health_episode = $12
      """,
      [
        Sql.network(tx),
        pointer.id,
        pointer.area,
        Atom.to_string(pointer.state),
        pointer.destination,
        data,
        pointer.health && Atom.to_string(pointer.health),
        pointer.last_verified_at,
        pointer.verified_by,
        pointer.broken_reason,
        pointer.broken_at,
        pointer.episode && Codec.encode(pointer.episode)
      ]
    )

    :ok
  end

  defp pointers(sql, params),
    do: sql |> Sql.rows(params) |> Enum.map(&pointer/1)

  defp pointer([data | health]) do
    values =
      @health
      |> Enum.zip(health)
      |> Map.new(fn
        {:health, value} -> {:health, value && health(value)}
        {:episode, value} -> {:episode, value && Codec.decode(value)}
        {key, value} -> {key, value}
      end)

    struct!(Codec.decode(data), values)
  end

  defp health("ok"), do: :ok
  defp health("broken"), do: :broken
  defp health("stale"), do: :stale

  @impl true
  def get_revision(reader, id) do
    case Sql.objects(
           "SELECT data FROM knowledge.pointer_revisions WHERE network_id = $1 AND id = $2" <>
             Sql.for_update(reader),
           [Sql.network(reader), id]
         ) do
      [revision] -> revision
      [] -> nil
    end
  end

  @impl true
  def get_revisions(_reader, []), do: []

  def get_revisions(reader, ids) do
    Sql.objects(
      "SELECT data FROM knowledge.pointer_revisions WHERE network_id = $1 AND id = ANY($2)" <>
        Sql.for_update(reader),
      [Sql.network(reader), ids]
    )
  end

  @impl true
  def revisions(reader, pointer_id) do
    Sql.objects(
      "SELECT data FROM knowledge.pointer_revisions WHERE network_id = $1 AND pointer_id = $2 ORDER BY seq" <>
        Sql.for_update(reader),
      [Sql.network(reader), pointer_id]
    )
  end

  @impl true
  def revisions_of(_reader, []), do: []

  def revisions_of(reader, pointer_ids) do
    Sql.objects(
      "SELECT data FROM knowledge.pointer_revisions WHERE network_id = $1 AND pointer_id = ANY($2) ORDER BY seq" <>
        Sql.for_update(reader),
      [Sql.network(reader), pointer_ids]
    )
  end

  @impl true
  def list_revisions(reader, f) do
    Sql.objects(
      """
      SELECT data FROM knowledge.pointer_revisions
      WHERE network_id = $1
        AND ($2::text[] IS NULL OR area = ANY($2))
        AND ($3::text[] IS NULL OR state = ANY($3))
      ORDER BY seq
      """ <> Sql.for_update(reader),
      [Sql.network(reader), f[:areas], states(f[:states])]
    )
  end

  @impl true
  def save_revision(tx, revision) do
    Sql.run(
      """
      INSERT INTO knowledge.pointer_revisions (network_id, id, pointer_id, area, state, data)
      VALUES ($1, $2, $3, $4, $5, $6)
      ON CONFLICT (network_id, id) DO UPDATE SET area = $4, state = $5, data = $6
      """,
      [
        Sql.network(tx),
        revision.id,
        revision.pointer_id,
        revision.area,
        Atom.to_string(revision.state),
        Codec.encode(revision)
      ]
    )

    :ok
  end

  @impl true
  def links_of(reader, pointer_id) do
    links(reader, "pointer_id = $2", [pointer_id])
  end

  @impl true
  def links_from(_reader, _type, []), do: []

  def links_from(reader, type, ids) do
    links(reader, "from_type = $2 AND from_id = ANY($3)", [Atom.to_string(type), ids])
  end

  @impl true
  def put_link(tx, link) do
    Sql.run(
      """
      INSERT INTO knowledge.pointer_links (network_id, pointer_id, from_type, from_id, use_note)
      VALUES ($1, $2, $3, $4, $5)
      ON CONFLICT (network_id, pointer_id, from_type, from_id) DO UPDATE SET use_note = $5
      """,
      [
        Sql.network(tx),
        link.pointer_id,
        Atom.to_string(link.from_type),
        link.from_id,
        link.use_note
      ]
    )

    :ok
  end

  @impl true
  def delete_link(tx, pointer_id, type, id) do
    Sql.run(
      "DELETE FROM knowledge.pointer_links WHERE network_id = $1 AND pointer_id = $2 AND from_type = $3 AND from_id = $4",
      [Sql.network(tx), pointer_id, Atom.to_string(type), id]
    )

    :ok
  end

  # `filter` is a constant of this module, never user input.
  defp links(reader, filter, params) do
    for [pointer_id, type, from_id, use_note] <-
          Sql.rows(
            "SELECT pointer_id, from_type, from_id, use_note FROM knowledge.pointer_links " <>
              "WHERE network_id = $1 AND #{filter} ORDER BY seq" <> Sql.for_update(reader),
            [Sql.network(reader) | params]
          ) do
      %PointerLink{
        pointer_id: pointer_id,
        from_type: from_type(type),
        from_id: from_id,
        use_note: use_note
      }
    end
  end

  defp from_type("claim"), do: :claim
  defp from_type("entity"), do: :entity

  defp states(nil), do: nil
  defp states(states), do: Enum.map(states, &Atom.to_string/1)
end
