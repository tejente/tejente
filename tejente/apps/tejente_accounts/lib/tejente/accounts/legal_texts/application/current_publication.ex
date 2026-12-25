defmodule Tejente.Accounts.LegalTexts.Application.CurrentPublication do
  @moduledoc "LT1, LT2: the legal texts in force, or nil. Anybody may ask: they are public pages."
  use Tejente.Shared.UseCase

  @impl true
  def run(_input, deps \\ deps()), do: {:ok, deps.repository.latest()}

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.LegalTexts)
end
