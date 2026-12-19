defmodule Tejente.Accounts.Shared.Domain.UserId do
  @moduledoc "Identity of a user, shared by the Accounts modules (users, api_keys)."
  use Tejente.Shared.Uuid
end
