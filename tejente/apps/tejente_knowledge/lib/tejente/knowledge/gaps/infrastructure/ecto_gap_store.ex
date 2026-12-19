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
  def list(reader, f) do
    Sql.objects(
      """
      SELECT data FROM knowledge.gaps
      WHERE network_id = $1
        AND ($2::text IS NULL OR area = $2)
        AND ($3::text[] IS NULL OR state = ANY($3))
        AND ($4::text IS NULL OR proposal = $4)
      ORDER BY seq
      """ <> Sql.for_update(reader),
      [
        Sql.network(reader),
        f[:area],
        f[:states] && Enum.map(f[:states], &Atom.to_string/1),
        f[:proposal]
      ]
    )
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
