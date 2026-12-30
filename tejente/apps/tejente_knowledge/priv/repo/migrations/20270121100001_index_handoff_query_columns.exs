defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.IndexHandoffQueryColumns do
  use Ecto.Migration

  # PF19 (SPRINT-157): one index for each side, joined by the planner, and one by the end, whose NULLs are the
  # rows the fill has not reached. Concurrently, dropping first what a failed build left.
  @disable_ddl_transaction true
  @disable_migration_lock true

  def up do
    for index <- indexes() do
      drop_if_exists index
      create index
    end
  end

  def down, do: Enum.each(indexes(), &drop_if_exists/1)

  defp indexes do
    for {column, name} <- [
          sender: :handoffs_sender,
          recipient: :handoffs_recipient,
          expires_at: :handoffs_expiry
        ] do
      index(:handoffs, [:network_id, column],
        prefix: "knowledge",
        name: name,
        concurrently: true
      )
    end
  end
end
