defmodule Tejente.Networks.Memberships.Application.Permissions do
  @moduledoc """
  Members of a network: any member may see the directory (`networks.member.read`, ADR-044); the instance
  account only invites the first administrator (`networks.membership.invite_first_admin`, AUTH22), and a network
  admin manages them (`networks.member.manage`, ADR-035) from the web or an agent key. Each person sets
  their own wake preference (`networks.member.wake`, MC19).
  """
  use Tejente.Shared.Permissions,
      ~w(networks.membership.invite_first_admin networks.member.manage networks.member.read networks.member.wake)
end
