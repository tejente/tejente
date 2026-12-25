defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.AddKeyToKnowledgeEventSubscriptions do
  use Ecto.Migration

  # MC36 (ADR-124): the key or OAuth connection that subscribed last, and its user. Ids only, both nullable:
  # rows from before have none and the previous release keeps working on the table during a rolling update.
  @prefix "knowledge"

  def change do
    alter table(:event_subscriptions, prefix: @prefix) do
      add :key_id, :text
      add :user_id, :text
    end
  end
end
