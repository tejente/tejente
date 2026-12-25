defmodule Tejente.Accounts.LegalTexts.Domain.PlatformRoles do
  @moduledoc "Port: the configured roles (AUTH21), which the module of the users keeps."

  @doc "By name; only the names are used here."
  @callback roles() :: %{String.t() => term()}
end
