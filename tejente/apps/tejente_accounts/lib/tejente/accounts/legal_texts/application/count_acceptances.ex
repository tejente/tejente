defmodule Tejente.Accounts.LegalTexts.Application.CountAcceptances do
  @moduledoc """
  LT18: how many accounts have accepted the publication in force and how many have not, platform accounts apart:
  numbers only. `{:ok, nil}` while nothing is published. Only who publishes the texts. `input`: `actor`.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Accounts.LegalTexts.Application.Permissions
  alias Tejente.Shared.Authorization

  @permission Permissions.fetch!("accounts.legal_texts.manage")

  @impl true
  def run(input, deps \\ deps()) do
    with :ok <- Authorization.authorize(input[:actor], @permission), do: {:ok, totals(deps)}
  end

  defp totals(deps) do
    with %{number: number} <- deps.repository.latest() do
      deps.acceptances.totals(number, Map.keys(deps.platform_roles.roles()))
      |> Map.put(:number, number)
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.LegalTexts)
end
