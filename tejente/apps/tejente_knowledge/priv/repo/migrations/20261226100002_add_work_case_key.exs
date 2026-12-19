defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.AddWorkCaseKey do
  use Ecto.Migration

  # One work per case, phase and visit (ADR-081), whatever two closings do at once. Built concurrently: the
  # table has rows.
  @disable_ddl_transaction true
  @disable_migration_lock true

  def change do
    create unique_index(:work_items, [:network_id, :case_id, :phase, :visit],
             prefix: "knowledge",
             where: "case_id IS NOT NULL",
             name: :work_items_one_per_case_visit,
             concurrently: true
           )
  end
end
