defmodule Tejente.Networks.AdminLog.Infrastructure.AccountsSubscriber do
  @moduledoc """
  What an admin of a network does in `accounts` (a password reset, a revoked agent) happens in another
  database transaction: `accounts` publishes `accounts.network_admin.acted.v1` with the change and this writes
  it in the log. Delivered at least once; `entry_id` keeps it to one entry.
  """
  use Tejente.Shared.EventSubscriber

  alias Tejente.AccountsContracts.NetworkAdminActed
  alias Tejente.Networks.AdminLog.Domain.Entry
  alias Tejente.Networks.AdminLog.Infrastructure.Persistence.EctoAdminLog

  @impl true
  def name, do: "networks.admin_log_accounts"

  @impl true
  def subscribed_to, do: [NetworkAdminActed]

  @impl true
  def handle(%NetworkAdminActed{} = e) do
    {:ok, at, _} = DateTime.from_iso8601(e.at)

    EctoAdminLog.record(
      Entry.new(e.network_id, %{
        at: at,
        by: e.by || "instance-admin",
        event: e.event,
        on: e.on,
        reason: e.reason,
        detail: e.detail,
        source_id: e.entry_id
      })
    )
  end
end
