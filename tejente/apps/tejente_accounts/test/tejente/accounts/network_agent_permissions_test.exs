defmodule Tejente.Accounts.NetworkAgentPermissionsTest do
  # AG1..AG3: the permissions of the admin of one network are given by the web, never delegated.
  use ExUnit.Case, async: true

  test "AG1 the manage_network permissions are internal: no role or key may carry them" do
    delegable = Tejente.Shared.Permissions.configured_delegable()

    for permission <- ~w(accounts.api_key.manage_network accounts.connection.manage_network) do
      assert permission in Tejente.Shared.Permissions.configured_internal()
      refute permission in delegable
    end
  end
end
