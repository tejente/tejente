defmodule Tejente.Accounts.LegalTexts.Application.ReadPublication do
  @moduledoc "LT6: one publication with its texts. `input`: `actor`, `number`."
  use Tejente.Shared.UseCase

  alias Tejente.Accounts.LegalTexts.Application.Permissions
  alias Tejente.Shared.Authorization

  @permission Permissions.fetch!("accounts.legal_texts.manage")

  @impl true
  def run(input, deps \\ deps()) do
    with :ok <- Authorization.authorize(input[:actor], @permission) do
      case deps.repository.find(input[:number]) do
        nil -> {:error, :not_found}
        publication -> {:ok, publication}
      end
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.LegalTexts)
end
