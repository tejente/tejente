defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.AddPointerHealth do
  use Ecto.Migration

  # The health of a pointer (ADR-063). New nullable columns, so nothing old reads or writes them: expand only;
  # rolling back drops them. They live beside `data` and not in it on purpose: a release that does not know them
  # would fail to read an object with fields it has not got.
  def change do
    alter table(:pointers, prefix: "knowledge") do
      add :health, :text
      add :last_verified_at, :timestamptz
      add :verified_by, :text
      add :broken_reason, :text
      add :broken_at, :timestamptz
      add :health_episode, :jsonb
    end
  end
end
