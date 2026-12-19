defmodule Tejente.Networks.Memberships.Application.Permissions do
  @moduledoc """
  Members of a network: any member may see the directory (`networks.member.read`, ADR-044); the instance admin adds the first one (`networks.membership.add`), and a network
  admin manages them (`networks.member.manage`, ADR-035) from the web or an agent key. Each person sets
  their own wake preference (`networks.member.wake`, MC19).
  """
  use Tejente.Shared.Permissions,
      ~w(networks.membership.add networks.member.manage networks.member.read networks.member.wake)
end
