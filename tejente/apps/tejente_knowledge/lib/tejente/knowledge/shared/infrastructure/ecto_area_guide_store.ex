defmodule Tejente.Knowledge.Shared.Infrastructure.EctoAreaGuideStore do
  @moduledoc "Examples of an area for extraction; `text` is not used yet."
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.AreaGuideStore

  alias Tejente.Knowledge.Shared.Infrastructure.{Codec, Sql}

  @impl true
  def add_example(tx, area, example) do
    Sql.run(
      "INSERT INTO knowledge.guide_examples (network_id, area, data) VALUES ($1, $2, $3)",
      [Sql.network(tx), area, Codec.encode(example)]
    )

    :ok
  end

  @impl true
  def remove_examples(tx, area, claim) do
    Sql.run(
      """
      DELETE FROM knowledge.guide_examples
      WHERE network_id = $1 AND area = $2 AND data->'$am'->>'claim' = $3
      """,
      [Sql.network(tx), area, claim]
    )

    :ok
  end

  @doc "The `k` most recent examples of the area, oldest first."
  @impl true
  def similar(scope, area, _text, k) do
    """
    SELECT data FROM knowledge.guide_examples
    WHERE network_id = $1 AND area = $2 ORDER BY seq DESC LIMIT $3
    """
    |> Sql.objects([Sql.network(scope), area, k])
    |> Enum.reverse()
  end
end
