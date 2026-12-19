defmodule Tejente.Networks.Shared.Infrastructure.Repo.Migrations.AddSettingsRetiredAreasAndVersion do
  use Ecto.Migration

  # Area administration (AR): the ids of retired areas stay reserved and settings carry a version for
  # optimistic locking. Expand step 1 of 2: the columns are added nullable (readers treat null as
  # empty / 0); the defaults come in the next migration.
  @prefix "networks"

  def change do
    alter table(:settings, prefix: @prefix) do
      add :retired_area_ids, {:array, :text}
      add :version, :integer
    end
  end
end
