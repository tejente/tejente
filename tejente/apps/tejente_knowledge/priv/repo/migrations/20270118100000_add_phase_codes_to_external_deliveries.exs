defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.AddPhaseCodesToExternalDeliveries do
  use Ecto.Migration

  # The notice of a phase an external system does (SPRINT-150, ADR-143): the work and visit its links are
  # for, the generation of its code, since when the code counts, when it was ended and whether the owner of
  # the area was told. Never the code. Nullable columns, which the release before
  # neither reads nor writes: expand. No generation is the first one. Rolling back drops them with what they hold.
  @prefix "knowledge"

  def change do
    alter table(:external_deliveries, prefix: @prefix) do
      add(:work_id, :text, null: true)
      add(:visit, :integer, null: true)
      add(:generation, :integer, null: true)
      add(:first_delivered_at, :timestamptz, null: true)
      add(:code_ended_at, :timestamptz, null: true)
      add(:handed_off_at, :timestamptz, null: true)
    end
  end
end
