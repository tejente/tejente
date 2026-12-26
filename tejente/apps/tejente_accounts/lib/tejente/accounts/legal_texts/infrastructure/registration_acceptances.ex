defmodule Tejente.Accounts.LegalTexts.Infrastructure.RegistrationAcceptances do
  @moduledoc """
  Adapter of `LegalAcceptances` (LT12): what a new account accepted, written by the transaction that writes the
  account.
  """
  @behaviour Tejente.Accounts.Users.Domain.LegalAcceptances

  alias Tejente.Accounts.LegalTexts.Domain.Acceptance
  alias Tejente.Accounts.LegalTexts.Infrastructure.Persistence.EctoAcceptanceRepository

  @impl true
  def record(user_id, shown, at),
    do: EctoAcceptanceRepository.add(Acceptance.new(user_id, shown, at))
end
