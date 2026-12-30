defmodule Tejente.Knowledge.Gaps.Infrastructure.EctoGapStore do
  @moduledoc "Gaps: the object in `data`, filter columns beside it."
  @behaviour Tejente.Knowledge.Gaps.Domain.GapStore

  alias Tejente.Knowledge.Shared.Infrastructure.{Codec, Sql}

  @impl true
  def get(reader, id) do
    case Sql.objects(
           "SELECT data FROM knowledge.gaps WHERE network_id = $1 AND id = $2" <>
             Sql.for_update(reader),
           [Sql.network(reader), id]
         ) do
      [gap] -> gap
      [] -> nil
    end
  end

  @impl true
  def get_many(_reader, []), do: []

  def get_many(reader, ids) do
    Sql.objects(
      """
      SELECT t.data FROM unnest($2::text[]) WITH ORDINALITY AS wanted(id, n)
      JOIN knowledge.gaps t ON t.network_id = $1 AND t.id = wanted.id
      ORDER BY wanted.n
      """ <> if(Sql.for_update(reader) == "", do: "", else: " FOR UPDATE OF t"),
      [Sql.network(reader), ids]
    )
  end

  @impl true
  def list(_reader, %{areas: []}), do: []

  def list(reader, f) do
    Sql.objects(
      """
      SELECT #{if f[:vector] == false, do: "data #- '{f,vector}'", else: "data"} FROM knowledge.gaps
      WHERE network_id = $1
        AND ($2::text IS NULL OR area = $2)
        AND ($3::text[] IS NULL OR state = ANY($3))
        AND ($4::text IS NULL OR proposal = $4)
        AND ($5::text[] IS NULL OR area = ANY($5))
      ORDER BY seq
      """ <> Sql.for_update(reader),
      [
        Sql.network(reader),
        f[:area],
        f[:states] && Enum.map(f[:states], &Atom.to_string/1),
        f[:proposal],
        f[:areas]
      ]
    )
  end

  @impl true
  def count_by_area(_reader, [], _states), do: []

  def count_by_area(reader, areas, states) do
    rows =
      Sql.rows(
        """
        SELECT area, state, count(*), count(*) FILTER (WHERE data->'f'->'origin'->>'$a' = 'declared')
        FROM knowledge.gaps
        WHERE network_id = $1 AND area = ANY($2) AND state = ANY($3)
        GROUP BY 1, 2
        """,
        [Sql.network(reader), areas, Enum.map(states, &Atom.to_string/1)]
      )

    # sorted here: the database's collation need not order as the in-memory adapter does
    for [area, state, count, declared] <- Enum.sort(rows),
        do: %{
          area: area,
          state: String.to_existing_atom(state),
          count: count,
          declared: declared
        }
  end

  @impl true
  def save(tx, gap) do
    Sql.run(
      """
      INSERT INTO knowledge.gaps (network_id, id, area, state, proposal, data)
      VALUES ($1, $2, $3, $4, $5, $6)
      ON CONFLICT (network_id, id) DO UPDATE
      SET area = $3, state = $4, proposal = $5, data = $6
      """,
      [
        Sql.network(tx),
        gap.id,
        gap.area,
        Atom.to_string(gap.state),
        gap.proposal,
        Codec.encode(gap)
      ]
    )

    :ok
  end
end
