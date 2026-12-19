defmodule Tejente.Accounts.Shared.Infrastructure.Repo.Migrations.AddFullToApiKeys do
  use Ecto.Migration

  # AK1. Expand step 1 of 2: a key may be `full` (it acts with whatever its owner may do in the network
  # at each call, with no stored list). Nullable; readers treat a null `full` as false.
  @prefix "accounts"

  def change do
    alter table(:api_keys, prefix: @prefix) do
      add :full, :boolean
    end
  end
end
