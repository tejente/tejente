defmodule Tejente.Accounts.OAuth.Permissions do
  @moduledoc """
  `manage_network` is what the admin of one network acts with to list and revoke the OAuth connections of that
  network (AG1, AG3): the web gives it to an actor after checking the membership flag. No role grants it and no key
  carries it.
  """
  use Tejente.Shared.Permissions, internal: ~w(accounts.connection.manage_network)
end
