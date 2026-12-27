defmodule Tejente.Knowledge.Claims.Infrastructure.EctoClaimStore do
  @moduledoc """
  Claims and their temporal projection (ADR-011): every
  `save` upserts the claim and appends a snapshot to `claim_states` stamped by
  the clock. Lists keep the order of first save (`seq`). A read with a `Tx`
  locks the rows it returns (ADR-017).
  """
  @behaviour Tejente.Knowledge.Claims.Domain.ClaimStore

  alias Tejente.Knowledge.Shared.Infrastructure.{Codec, Sql}

  @impl true
  def get(reader, id) do
    case Sql.objects(
           "SELECT data FROM knowledge.claims WHERE network_id = $1 AND id = $2" <>
             Sql.for_update(reader),
           [Sql.network(reader), id]
         ) do
      [claim] -> claim
      [] -> nil
    end
  end

  @impl true
  def ids(reader, states) do
    for [id] <-
          Sql.rows(
            "SELECT id FROM knowledge.claims WHERE network_id = $1 AND state = ANY($2) ORDER BY seq",
            [Sql.network(reader), Enum.map(states, &Atom.to_string/1)]
          ),
        do: id
  end

  @impl true
  def get_many(reader, ids) do
    Sql.objects(
      """
      SELECT c.data FROM unnest($2::text[]) WITH ORDINALITY AS wanted(id, n)
      JOIN knowledge.claims c ON c.network_id = $1 AND c.id = wanted.id
      ORDER BY wanted.n
      """ <> if(Sql.for_update(reader) == "", do: "", else: " FOR UPDATE OF c"),
      [Sql.network(reader), ids]
    )
  end

  @impl true
  def count_by_access(_reader, []), do: []

  def count_by_access(reader, ids) do
    for [area, visibility, owner, count] <-
          Sql.rows(
            """
            SELECT area, data->'f'->>'visibility', data->'f'->>'owner', count(*)
            FROM knowledge.claims
            WHERE network_id = $1 AND id = ANY($2)
            GROUP BY 1, 2, 3
            """,
            [Sql.network(reader), ids]
          ),
        do: %{area: area, visibility: visibility, owner: owner, count: count}
  end

  @impl true
  def count_by_area(reader, states) do
    rows =
      Sql.rows(
        """
        SELECT area, state, count(*) FROM knowledge.claims
        WHERE network_id = $1 AND state = ANY($2)
        GROUP BY 1, 2
        """,
        [Sql.network(reader), Enum.map(states, &Atom.to_string/1)]
      )

    # sorted here: the database's collation need not order as the in-memory adapter does
    for [area, state, count] <- Enum.sort(rows),
        do: %{area: area, state: String.to_existing_atom(state), count: count}
  end

  @impl true
  def count_by_group(_reader, [], _by), do: []

  def count_by_group(reader, areas, by) do
    rows =
      Sql.rows(
        """
        SELECT c.area, t.tag, c.data->'f'->>'visibility', c.state, count(*)
        FROM knowledge.claims c
        LEFT JOIN LATERAL (
          SELECT DISTINCT x.value AS tag FROM jsonb_array_elements_text(
            CASE WHEN jsonb_typeof(c.data->'f'->'tags') = 'array'
                 THEN c.data->'f'->'tags' ELSE '[]'::jsonb END) AS x(value)
        ) t ON $3
        WHERE c.network_id = $1 AND c.area = ANY($2)
        GROUP BY 1, 2, 3, 4
        """,
        [Sql.network(reader), areas, by == :tag]
      )

    # sorted here: the database's collation need not order as the in-memory adapter does
    rows
    |> Enum.group_by(
      fn [area, tag, visibility, _state, _count] -> {area, tag, visibility} end,
      fn [_area, _tag, _visibility, state, count] -> {String.to_existing_atom(state), count} end
    )
    |> Enum.sort()
    |> Enum.map(fn {{area, tag, visibility}, states} ->
      %{
        area: area,
        tag: tag,
        visibility: visibility,
        count: Enum.sum_by(states, &elem(&1, 1)),
        counts_by_state: Map.new(states)
      }
    end)
  end

  @impl true
  def members(_reader, [], _tag, _states), do: []

  def members(reader, areas, tag, states) do
    rows =
      Sql.rows(
        """
        SELECT id, area, data->'f'->>'visibility', state FROM knowledge.claims
        WHERE network_id = $1 AND area = ANY($2) AND state = ANY($3)
          AND CASE
                WHEN $4 THEN true
                WHEN $5::text IS NOT NULL THEN coalesce(data->'f'->'tags' ? $5::text, false)
                WHEN jsonb_typeof(data->'f'->'tags') = 'array'
                  THEN jsonb_array_length(data->'f'->'tags') = 0
                ELSE true
              END
        """,
        [
          Sql.network(reader),
          areas,
          Enum.map(states, &Atom.to_string/1),
          tag == :any,
          if(is_binary(tag), do: tag)
        ]
      )

    # sorted here: the database's collation need not order as the in-memory adapter does
    for [id, area, visibility, state] <- Enum.sort(rows),
        do: %{
          id: id,
          area: area,
          visibility: visibility,
          state: String.to_existing_atom(state)
        }
  end

  @impl true
  def facets(_reader, []), do: []

  def facets(reader, ids) do
    for [id, area, visibility] <-
          Sql.rows(
            """
            SELECT id, area, data->'f'->>'visibility' FROM knowledge.claims
            WHERE network_id = $1 AND id = ANY($2)
            """,
            [Sql.network(reader), ids]
          ),
        do: %{id: id, area: area, visibility: visibility}
  end

  @impl true
  def list(reader, f) do
    Sql.objects(
      """
      SELECT data FROM knowledge.claims
      WHERE network_id = $1
        AND ($2::text IS NULL OR area = $2)
        AND ($3::text[] IS NULL OR state = ANY($3))
        AND ($4::timestamptz IS NULL OR valid_until < $4)
        AND ($5::text IS NULL OR source_location = $5)
        AND ($6::timestamptz IS NULL OR state = 'expired' OR valid_until <= $6)
        AND ($7::text IS NULL OR data->'f'->'source'->'$am'->>'vault_ref' = $7)
      ORDER BY seq
      """ <> Sql.for_update(reader),
      [
        Sql.network(reader),
        f[:area],
        f[:states] && Enum.map(f[:states], &Atom.to_string/1),
        f[:expiring_before],
        f[:source_location],
        f[:ended_by],
        f[:vault_ref]
      ]
    )
  end

  @impl true
  def save(tx, claim) do
    data = Codec.encode(claim)
    network = Sql.network(tx)

    Sql.run(
      """
      INSERT INTO knowledge.claims (network_id, id, area, state, valid_until, source_location, data)
      VALUES ($1, $2, $3, $4, $5, $6, $7)
      ON CONFLICT (network_id, id) DO UPDATE
      SET area = $3, state = $4, valid_until = $5, source_location = $6, data = $7
      """,
      [
        network,
        claim.id,
        claim.area,
        Atom.to_string(claim.state),
        claim.valid_until,
        claim.source.location,
        data
      ]
    )

    Sql.run(
      """
      INSERT INTO knowledge.claim_states (network_id, id, area, recorded_at, snapshot)
      VALUES ($1, $2, $3, $4, $5)
      """,
      [network, claim.id, claim.area, Sql.now(tx), data]
    )

    :ok
  end

  @impl true
  def get_at(scope, id, at) do
    case Sql.objects(
           """
           SELECT snapshot FROM knowledge.claim_states
           WHERE network_id = $1 AND id = $2 AND recorded_at <= $3
           ORDER BY recorded_at DESC, seq DESC LIMIT 1
           """,
           [Sql.network(scope), id, at]
         ) do
      [claim] -> claim
      [] -> nil
    end
  end

  # A claim can move (MV1), so the area only picks the claims that were ever in it: where each one was at `at`
  # is what its latest snapshot of any area says.
  @impl true
  def list_at(scope, area, at) do
    Sql.objects(
      """
      SELECT latest.snapshot FROM (
        SELECT DISTINCT id FROM knowledge.claim_states
        WHERE network_id = $1 AND area = $2 AND recorded_at <= $3
      ) passed
      CROSS JOIN LATERAL (
        SELECT s.area, s.snapshot FROM knowledge.claim_states s
        WHERE s.network_id = $1 AND s.id = passed.id AND s.recorded_at <= $3
        ORDER BY s.recorded_at DESC, s.seq DESC LIMIT 1
      ) latest
      JOIN knowledge.claims c ON c.network_id = $1 AND c.id = passed.id
      WHERE latest.area = $2
      ORDER BY c.seq
      """,
      [Sql.network(scope), area, at]
    )
  end
end
