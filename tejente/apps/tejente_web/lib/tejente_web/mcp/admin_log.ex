defmodule TejenteWeb.Mcp.AdminLog do
  @moduledoc """
  The `admin_log` tool (SPRINT-042, ADM3, ADM4): what was done to the people of a network. It needs
  `networks.member.manage`, and the use case the `admin` flag of the membership. It only reads: nothing writes,
  edits or deletes an entry.
  """
  alias Tejente.Networks.AdminLog.Application.ListAdminLog
  alias Tejente.Networks.Memberships.Application.Permissions
  alias TejenteWeb.Mcp.ToolKit

  @manage Permissions.fetch!("networks.member.manage")

  def call(args, session) do
    ToolKit.admin_call(
      session,
      args,
      @manage,
      fn actor, network, cmd ->
        input = Map.take(cmd, [:actor_id, :event, :from, :until, :cursor, :limit])
        ListAdminLog.run(Map.merge(input, %{actor: actor, network: network}))
      end,
      tool: :admin_log
    )
  end
end
