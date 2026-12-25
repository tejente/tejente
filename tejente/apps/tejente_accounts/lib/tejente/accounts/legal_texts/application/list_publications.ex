defmodule Tejente.Accounts.LegalTexts.Application.ListPublications do
  @moduledoc "LT6: every publication, the newest first, without the texts. `input`: `actor`."
  use Tejente.Shared.UseCase

  alias Tejente.Accounts.LegalTexts.Application.Permissions
  alias Tejente.Shared.Authorization

  @permission Permissions.fetch!("accounts.legal_texts.manage")

  @impl true
  def run(input, deps \\ deps()) do
    with :ok <- Authorization.authorize(input[:actor], @permission),
         do: {:ok, deps.repository.history()}
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.LegalTexts)
end
