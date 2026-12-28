defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.AddRecordedAtIndexToClaimStates do
  use Ecto.Migration

  # What `catch_up` asks first (CH5, ADR-138): the claims of a network saved after a date, without going
  # through every older snapshot. Built concurrently: the table has rows. A concurrent build that fails
  # leaves an invalid index under the name, so it is dropped first. Expand only; rolling back drops it.
  @disable_ddl_transaction true
  @disable_migration_lock true

  def up do
    drop_if_exists recorded_index()
    create recorded_index()
  end

  def down, do: drop_if_exists(recorded_index())

  defp recorded_index,
    do:
      index(:claim_states, [:network_id, :recorded_at, :id],
        prefix: "knowledge",
        name: :claim_states_recorded,
        concurrently: true
      )
end
