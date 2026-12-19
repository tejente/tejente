defmodule Tejente.EventBus.Migration do
  @moduledoc """
  Outbox tables for a context. Call it from a migration of the context repo:

      def change, do: Tejente.EventBus.Migration.change(prefix: "<ctx>")

  and, in a later migration that runs outside a transaction (concurrent index),
  `add_retention_index/1` for the retention prune (BUS1).
  """
  use Ecto.Migration

  def change(opts) do
    prefix = Keyword.fetch!(opts, :prefix)

    create table(:domain_events, prefix: prefix, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :position, :bigserial, null: false
      add :name, :string, null: false
      add :aggregate_id, :string, null: false
      add :payload, :map, null: false
      add :occurred_on, :utc_datetime_usec, null: false
    end

    create unique_index(:domain_events, [:position], prefix: prefix)
    create index(:domain_events, [:name], prefix: prefix)

    create table(:event_deliveries, prefix: prefix) do
      add :event_id,
          references(:domain_events, type: :uuid, prefix: prefix, on_delete: :delete_all),
          null: false

      add :subscriber, :string, null: false
      add :status, :string, null: false, default: "pending"
      add :attempts, :integer, null: false, default: 0

      add :next_attempt_at, :utc_datetime_usec,
        null: false,
        default: fragment("clock_timestamp()")

      add :locked_until, :utc_datetime_usec
      add :last_error, :text
      add :processed_at, :utc_datetime_usec
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:event_deliveries, [:event_id, :subscriber], prefix: prefix)

    create index(:event_deliveries, [:subscriber, :next_attempt_at],
             prefix: prefix,
             where: "status = 'pending'",
             name: :event_deliveries_due_index
           )

    create index(:event_deliveries, [:status, :updated_at], prefix: prefix)
  end

  @doc """
  Index on `domain_events (occurred_on)` used by the retention prune. Call it from a
  migration with `@disable_ddl_transaction true` and `@disable_migration_lock true`:

      def change, do: Tejente.EventBus.Migration.add_retention_index(prefix: "<ctx>")
  """
  def add_retention_index(opts) do
    prefix = Keyword.fetch!(opts, :prefix)
    create_if_not_exists index(:domain_events, [:occurred_on], prefix: prefix, concurrently: true)
  end
end
