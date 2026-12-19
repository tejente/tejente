defmodule Tejente.Accounts.Users.Domain.PasswordGenerator do
  @moduledoc "Port: makes the temporary passwords an admin hands over (AUTH14)."
  @callback generate() :: String.t()
end
