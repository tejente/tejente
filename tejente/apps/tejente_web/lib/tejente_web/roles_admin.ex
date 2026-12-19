defmodule TejenteWeb.RolesAdmin do
  @moduledoc """
  RO1: the actor that runs the role-catalog use cases (`networks.role.*`). The screens and the MCP tools call
  `acting/1` for a caller they have already let through (the web session of a member of the network, a key
  that holds `networks.member.manage` in the `member` tool, or one that holds `networks.role.read` or
  `networks.role.write` in the `role` tool), exactly as `AccountsAdmin` builds a small actor. The identity
  of the caller stays, because every role use case still reads **from the membership, on every call**
  whether that person administers the network: the permission opens the door, the `admin` flag decides.
  """
  alias Tejente.Shared.Actor

  @permissions ~w(networks.role.manage networks.role.read networks.role.write)

  @doc "The same caller holding the role-catalog permissions and nothing else."
  @spec acting(Actor.t()) :: Actor.t()
  def acting(%Actor{} = actor), do: %{actor | permissions: MapSet.new(@permissions)}
end
