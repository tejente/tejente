defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.CreateKnowledgeOutbox do
  use Ecto.Migration

  def change, do: Tejente.EventBus.Migration.change(prefix: "knowledge")
end
