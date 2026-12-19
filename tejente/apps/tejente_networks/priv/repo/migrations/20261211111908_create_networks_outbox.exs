defmodule Tejente.Networks.Shared.Infrastructure.Repo.Migrations.CreateNetworksOutbox do
  use Ecto.Migration

  def change, do: Tejente.EventBus.Migration.change(prefix: "networks")
end
