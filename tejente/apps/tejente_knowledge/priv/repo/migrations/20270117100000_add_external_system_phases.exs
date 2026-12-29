defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.AddExternalSystemPhases do
  use Ecto.Migration

  # A phase of a workflow done by an external system (SPRINT-150, ADR-143): which phases of a version are of a
  # system, and which system has a work, both beside `data` so that the release before loads it. Nullable
  # columns: expand. Rolling back drops them with what they hold.
  @prefix "knowledge"

  def change do
    alter table(:workflow_versions, prefix: @prefix) do
      add(:systems, :jsonb, null: true)
    end

    alter table(:work_items, prefix: @prefix) do
      add(:system, :text, null: true)
    end
  end
end
