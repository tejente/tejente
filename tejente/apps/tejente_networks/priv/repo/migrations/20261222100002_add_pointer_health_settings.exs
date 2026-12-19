defmodule Tejente.Networks.Shared.Infrastructure.Repo.Migrations.AddPointerHealthSettings do
  use Ecto.Migration

  # The days of the health of pointers (ADR-063). Null = the fixed ones of the core, so nothing changes in a
  # network nobody touched. Expand only; `change` rolls back by dropping the columns.
  def change do
    alter table(:settings, prefix: "networks") do
      add :pointer_freshness_days, :integer
      add :pointer_unanswered_days, :integer
    end
  end
end
