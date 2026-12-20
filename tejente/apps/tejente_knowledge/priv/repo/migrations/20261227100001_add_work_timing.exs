defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.AddWorkTiming do
  use Ecto.Migration

  # The expected time of a phase work (ADR-082). Nullable, beside `data`: an earlier release ignores them.
  def change do
    alter table(:work_items, prefix: "knowledge") do
      add :expected_time, :text
      add :expected_at, :timestamptz
      add :late_at, :timestamptz
    end
  end
end
