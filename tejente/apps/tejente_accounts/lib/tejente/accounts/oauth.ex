defmodule Tejente.Accounts.OAuth do
  @moduledoc """
  The OAuth server of the MCP (request 12): who may authorize an agent, with e-mail and PIN, on top of
  Boruta, which owns the `oauth_*` tables of its own. The web serves the endpoints and the pages; this
  context knows the people and keeps the PINs and the record of every connection.

  A PIN is 6 digits, hashed with a salt, valid 10 minutes, used once and limited to 5 attempts. Asking
  for one never says whether the address belongs to anybody: the answer is the same, and only a member of the
  network asked for gets a mail.
  """
  use Boundary,
    top_level?: true,
    deps: [
      Tejente.Shared,
      Tejente.Accounts.Shared.Domain,
      Tejente.Accounts.Shared.Infrastructure,
      Tejente.Accounts.Users.Domain,
      Tejente.Accounts.Users.Application,
      Tejente.AccountsContracts
    ],
    exports: :all
end
