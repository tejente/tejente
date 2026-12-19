defmodule Tejente.Accounts.ApiKeys.Application.Permissions do
  @moduledoc """
  Owners manage their own keys without a permission; `revoke_any` lets admins revoke any key. `manage_network` is what
  the admin of one network acts with to list and revoke the keys of that network (AG1, AG2): the web gives it to an
  actor after checking the membership flag.
  """
  use Tejente.Shared.Permissions,
    public: ~w(accounts.api_key.revoke_any),
    internal:
      ~w(accounts.api_key.check accounts.api_key.list_agents accounts.api_key.manage_network)
end
