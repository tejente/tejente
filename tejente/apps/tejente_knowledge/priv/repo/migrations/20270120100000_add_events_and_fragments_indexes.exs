defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.AddEventsAndFragmentsIndexes do
  use Ecto.Migration

  # PF22 (SPRINT-157). The log by network: `head` and `read_after` walked `events_pkey` past the rows of every
  # other network, and the recent events of some types did too. Fragments by vector: every search by meaning
  # read all of them. One by (network, type, seq) was measured and no plan of the large network used it. Built concurrently: the tables have rows. A concurrent build that fails leaves an invalid
  # index under the name, so it is dropped first. Expand only; rolling back drops them.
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
    [
      index(:events, [:network_id, :seq],
        prefix: "knowledge",
        name: :events_network_seq,
        concurrently: true
      ),
      index(:document_fragments, [:network_id, :vector_id],
        prefix: "knowledge",
        name: :document_fragments_vector,
        concurrently: true
      )
    ]
  end
end
