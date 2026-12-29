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
  def get_many(_reader, []), do: []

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
  def list(_reader, %{areas: []}), do: []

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
        AND ($8::jsonb IS NULL OR data->'f'->'suspicion_causes' @> $8)
        AND ($9::text[] IS NULL OR area = ANY($9))
      ORDER BY seq
      """ <> Sql.for_update(reader),
      [
        Sql.network(reader),
        f[:area],
        f[:states] && Enum.map(f[:states], &Atom.to_string/1),
        f[:expiring_before],
        f[:source_location],
        f[:ended_by],
        f[:vault_ref],
        f[:dispute] && [%{"f" => Codec.encode(%{origin: :dispute, ref: f.dispute})["$am"]}],
        f[:areas]
      ]
    )
  end

  # Past every `seq`: after an instant, no claim that ends at it comes.
  @last_seq 9_223_372_036_854_775_807

  # `valid_until` and `state` are columns, so under row level security the range still enters `claims_expiry`.
  @impl true
  def list_by_expiry(_reader, [], _states, _from, _limit), do: []

  def list_by_expiry(reader, areas, states, %DateTime{} = from, limit),
    do: list_by_expiry(reader, areas, states, {from, @last_seq}, limit)

  def list_by_expiry(reader, areas, states, {until, seq}, limit) do
    rows =
      Sql.rows(
        """
        SELECT data, valid_until, seq FROM knowledge.claims
        WHERE network_id = $1 AND valid_until >= $4 AND (valid_until > $4 OR seq > $5)
          AND area = ANY($2) AND state = ANY($3)
        ORDER BY valid_until, seq
        LIMIT $6
        """,
        [Sql.network(reader), areas, Enum.map(states, &Atom.to_string/1), until, seq, limit]
      )

    for [data, valid_until, seq] <- rows, do: {Codec.decode(data), {valid_until, seq}}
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

  # Only what compares two states is read of the snapshots, never a text. Each claim takes its latest save
  # up to each date, and its first one only when nothing of the older date is kept.
  @latest """
  SELECT snapshot -> 'f' AS f FROM knowledge.claim_states
  WHERE network_id = $1 AND id = saved.id AND ($3::timestamptz IS NULL OR recorded_at <= $3)
  ORDER BY recorded_at DESC, seq DESC LIMIT 1
  """

  @stated "ROW(x.f -> 'text', x.f -> 'type', x.f -> 'scope', x.f -> 'pointer', x.f -> 'context')"

  @impl true
  def changes(scope, since, until, settled) do
    """
    WITH saved AS (
      SELECT id, max(recorded_at) AS at FROM knowledge.claim_states
      WHERE network_id = $1 AND recorded_at > $2 AND ($3::timestamptz IS NULL OR recorded_at <= $3)
      GROUP BY id
    )
    SELECT saved.id, c.area, c.data -> 'f' ->> 'visibility', saved.at,
           n.f -> 'state' ->> '$a', n.f -> 'type' ->> '$a', n.f ->> 'visibility', n.area,
           b.f -> 'state' ->> '$a', b.f ->> 'visibility', b.area,
           #{String.replace(@stated, "x.", "n.")} IS NOT DISTINCT FROM #{String.replace(@stated, "x.", "b.")},
           first.f -> 'state' ->> '$a', (first.f ->> 'version')::int, first.f -> 'valid_from' ->> '$dt',
           margin.ats, margin.areas, margin.visibilities, margin.states, margin.same
    FROM saved
    JOIN knowledge.claims c ON c.network_id = $1 AND c.id = saved.id
    CROSS JOIN LATERAL (
      SELECT s.f, s.f ->> 'area' AS area FROM (#{@latest}) s
    ) n
    LEFT JOIN LATERAL (
      SELECT snapshot -> 'f' AS f, area FROM knowledge.claim_states
      WHERE network_id = $1 AND id = saved.id AND recorded_at <= $2
      ORDER BY recorded_at DESC, seq DESC LIMIT 1
    ) b ON true
    LEFT JOIN LATERAL (
      SELECT snapshot -> 'f' AS f FROM knowledge.claim_states
      WHERE network_id = $1 AND id = saved.id AND b.f IS NULL
      ORDER BY recorded_at, seq LIMIT 1
    ) first ON true
    CROSS JOIN LATERAL (
      SELECT array_agg(w.recorded_at ORDER BY w.recorded_at) AS ats,
             array_agg(w.area ORDER BY w.recorded_at) AS areas,
             array_agg(w.f ->> 'visibility' ORDER BY w.recorded_at) AS visibilities,
             array_agg(w.f -> 'state' ->> '$a' ORDER BY w.recorded_at) AS states,
             array_agg(#{String.replace(@stated, "x.", "n.")} IS NOT DISTINCT FROM #{String.replace(@stated, "x.", "w.")} ORDER BY w.recorded_at) AS same
      FROM (
        SELECT DISTINCT ON (recorded_at) recorded_at, area, snapshot -> 'f' AS f
        FROM knowledge.claim_states
        WHERE network_id = $1 AND id = saved.id AND recorded_at > $2 AND recorded_at <= $4
          AND ($3::timestamptz IS NULL OR recorded_at <= $3)
        ORDER BY recorded_at, seq DESC
      ) w
    ) margin
    WHERE c.data -> 'f' -> 'kind' ->> '$a' NOT IN ('change', 'move')
    """
    |> Sql.rows([Sql.network(scope), since, until, settled])
    |> Enum.map(&change/1)
  end

  defp change([
         id,
         area,
         visibility,
         at,
         state,
         type,
         was_visibility,
         was_area | before_and_first
       ]) do
    [b_state, b_visibility, b_area, same?, first_state, version, valid_from | margin] =
      before_and_first

    row = %{
      id: id,
      area: area,
      visibility: visibility,
      at: at,
      margin: states(margin),
      now: %{area: was_area, visibility: was_visibility, state: atom(state), type: atom(type)}
    }

    if b_state,
      do:
        Map.put(row, :before, %{
          area: b_area,
          visibility: b_visibility,
          state: atom(b_state),
          same_text?: same?
        }),
      else:
        Map.merge(row, %{
          before: nil,
          first: %{state: atom(first_state), version: version, valid_from: instant(valid_from)}
        })
  end

  # no save in the margin aggregates to nulls
  defp states([nil | _]), do: []

  defp states(columns) do
    Enum.zip_with(columns, fn [at, area, visibility, state, same?] ->
      %{at: at, area: area, visibility: visibility, state: atom(state), same_text?: same?}
    end)
  end

  defp atom(name), do: String.to_existing_atom(name)
  defp instant(nil), do: nil
  defp instant(iso), do: Codec.decode(%{"$dt" => iso})

  @impl true
  def snapshots_at(_scope, [], _at), do: %{}

  def snapshots_at(scope, ids, at) do
    """
    SELECT latest.snapshot FROM unnest($2::text[]) AS wanted(id)
    CROSS JOIN LATERAL (
      SELECT snapshot FROM knowledge.claim_states
      WHERE network_id = $1 AND id = wanted.id AND ($3::timestamptz IS NULL OR recorded_at <= $3)
      ORDER BY recorded_at DESC, seq DESC LIMIT 1
    ) latest
    """
    |> Sql.objects([Sql.network(scope), ids, at])
    |> Map.new(&{&1.id, &1})
  end

  @impl true
  def states_at(_scope, [], _until), do: %{}

  def states_at(scope, wanted, until) do
    {ids, ats} = Enum.unzip(wanted)
    same = "#{String.replace(@stated, "x.", "n.")} IS NOT DISTINCT FROM " <> then_stated()

    """
    SELECT DISTINCT ON (1, 2, 3, 4, 5)
           wanted.id, s.area, s.f ->> 'visibility', s.f -> 'state' ->> '$a', #{same}, s.recorded_at
    FROM unnest($2::text[], $3::timestamptz[]) AS wanted(id, at)
    CROSS JOIN LATERAL (
      SELECT recorded_at, area, snapshot -> 'f' AS f FROM knowledge.claim_states
      WHERE network_id = $1 AND id = wanted.id AND recorded_at <= wanted.at
        AND ($4::timestamptz IS NULL OR recorded_at <= $4)
      ORDER BY recorded_at DESC, seq DESC LIMIT 1
    ) s
    CROSS JOIN LATERAL (
      SELECT snapshot -> 'f' AS f FROM knowledge.claim_states
      WHERE network_id = $1 AND id = wanted.id AND ($4::timestamptz IS NULL OR recorded_at <= $4)
      ORDER BY recorded_at DESC, seq DESC LIMIT 1
    ) n
    ORDER BY 1, 2, 3, 4, 5, s.recorded_at DESC
    """
    |> Sql.rows([Sql.network(scope), ids, ats, until])
    |> Enum.group_by(&hd/1, fn [_id, area, visibility, state, same?, at] ->
      %{area: area, visibility: visibility, state: atom(state), same_text?: same?, at: at}
    end)
  end

  defp then_stated, do: String.replace(@stated, "x.", "s.")

  @impl true
  def snapshots_of(_scope, []), do: %{}

  def snapshots_of(scope, wanted) do
    {ids, ats} = Enum.unzip(wanted)

    """
    SELECT latest.snapshot FROM unnest($2::text[], $3::timestamptz[]) AS wanted(id, at)
    CROSS JOIN LATERAL (
      SELECT snapshot FROM knowledge.claim_states
      WHERE network_id = $1 AND id = wanted.id AND recorded_at <= wanted.at
      ORDER BY recorded_at DESC, seq DESC LIMIT 1
    ) latest
    """
    |> Sql.objects([Sql.network(scope), ids, ats])
    |> Map.new(&{&1.id, &1})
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
