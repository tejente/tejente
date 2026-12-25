defmodule Tejente.Accounts.LegalTexts.Application.Permissions do
  @moduledoc "LT4: who publishes the legal texts of the instance and reads their history."
  use Tejente.Shared.Permissions, ~w(accounts.legal_texts.manage)
end
