defmodule Tejente.Networks.AdminLog.Infrastructure.KnowledgeSubscriber do
  @moduledoc """
  Writes in the admin log what is done with the whole export of a network (NX13): it happens in `knowledge`,
  which publishes `knowledge.network_export.acted.v1` with the change. Delivered at least once; `entry_id`
  keeps it to one entry.
  """
  use Tejente.Shared.EventSubscriber

  alias Tejente.KnowledgeContracts.NetworkExportActed
  alias Tejente.Networks.AdminLog.Domain.Entry
  alias Tejente.Networks.AdminLog.Infrastructure.Persistence.EctoAdminLog

  @impl true
  def name, do: "networks.admin_log_knowledge"

  @impl true
  def subscribed_to, do: [NetworkExportActed]

  @impl true
  def handle(%NetworkExportActed{} = e) do
    {:ok, at, _} = DateTime.from_iso8601(e.at)

    EctoAdminLog.record(
      Entry.new(e.network_id, %{
        at: at,
        by: e.by,
        event: "export." <> e.action,
        detail: %{"exportId" => e.export_id},
        source_id: e.entry_id
      })
    )
  end
end
