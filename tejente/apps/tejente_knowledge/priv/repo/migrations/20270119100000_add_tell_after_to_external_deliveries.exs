defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.AddTellAfterToExternalDeliveries do
  use Ecto.Migration

  # When the owner of the area could not be told that a phase notice will bring no answer (SPRINT-150,
  # ADR-143): not before this, so the ones behind it are told meanwhile. Nullable, which the release before
  # neither reads nor writes: expand.
  @prefix "knowledge"

  def change do
    alter table(:external_deliveries, prefix: @prefix) do
      add(:tell_after, :timestamptz, null: true)
    end
  end
end
