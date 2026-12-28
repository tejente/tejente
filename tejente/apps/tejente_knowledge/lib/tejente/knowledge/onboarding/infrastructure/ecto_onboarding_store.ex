defmodule Tejente.Knowledge.Onboarding.Infrastructure.EctoOnboardingStore do
  @moduledoc "`OnboardingStore` on `knowledge.onboarding_choices`, one row per person (ADR-130)."
  @behaviour Tejente.Knowledge.Onboarding.Domain.OnboardingStore

  alias Tejente.Knowledge.Shared.Infrastructure.Sql

  @impl true
  def get(scope, actor) do
    """
    SELECT read_at, declined_at FROM knowledge.onboarding_choices
    WHERE network_id = $1 AND actor = $2
    """
    |> Sql.rows([Sql.network(scope), actor])
    |> case do
      [] -> nil
      [[read_at, declined_at]] -> %{read_at: read_at, declined_at: declined_at}
    end
  end

  @impl true
  def mark_read(tx, actor, at), do: mark(tx, actor, "read_at", at)

  @impl true
  def mark_declined(tx, actor, at), do: mark(tx, actor, "declined_at", at)

  # `column` is one of the two names above, never input
  defp mark(tx, actor, column, at) do
    Sql.run(
      """
      INSERT INTO knowledge.onboarding_choices AS c (network_id, actor, #{column})
      VALUES ($1, $2, $3)
      ON CONFLICT (network_id, actor) DO UPDATE SET #{column} = COALESCE(c.#{column}, EXCLUDED.#{column})
      """,
      [Sql.network(tx), actor, at]
    )

    :ok
  end
end
