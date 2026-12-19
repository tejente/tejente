defmodule Tejente.Networks.Roles.Application.Permissions do
  @moduledoc """
  The role catalog of a network (RO1, RP9). The real gate is the `admin` flag of the membership, read on
  every call. The screens and `member` build the actor that holds them for an admin they have just
  checked (see `RolesAdmin`); the MCP tool `role` first asks the key for `networks.role.read` or
  `networks.role.write`.
  """
  use Tejente.Shared.Permissions, ~w(networks.role.manage networks.role.read networks.role.write)
end
