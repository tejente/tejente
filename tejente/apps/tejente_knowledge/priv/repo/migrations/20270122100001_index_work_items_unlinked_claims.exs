defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.IndexWorkItemsUnlinkedClaims do
  use Ecto.Migration

  # PF19 (SPRINT-157): the works the fill has not linked yet, which the list reads from `data`, by area and
  # state so that before the fill it reads no more than the query it replaces. Empty once filled. Concurrently,
  # dropping first what a failed build left.
  @disable_ddl_transaction true
  @disable_migration_lock true

  def up do
    drop_if_exists unlinked_index()
    create unlinked_index()
  end

  def down, do: drop_if_exists(unlinked_index())

  defp unlinked_index,
    do:
      index(:work_items, [:network_id, :area, :state],
        prefix: "knowledge",
        name: :work_items_unlinked,
        where: "claims_linked IS NULL",
        concurrently: true
      )
end
