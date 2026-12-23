defmodule Tejente.Knowledge.Shared.Infrastructure.Repo.Migrations.AddLeaseToKnowledgeEventSubscriptions do
  use Ecto.Migration

  # MC26-MC29 (ADR-112): which server delivers a subscription and until when. Only nullable columns, so the
  # previous release keeps working on the table during a rolling update; the `tenant` policy covers them.
  @prefix "knowledge"

  def change do
    alter table(:event_subscriptions, prefix: @prefix) do
      add :owner, :text
      add :generation, :bigint
      add :lease_until, :timestamptz
    end
  end
end
