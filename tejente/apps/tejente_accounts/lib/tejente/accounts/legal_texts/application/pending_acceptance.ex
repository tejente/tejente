defmodule Tejente.Accounts.LegalTexts.Application.PendingAcceptance do
  @moduledoc """
  LT14, LT15: `{:ok, number}` of the publication in force when the signed-in person has not accepted it; `{:ok,
  nil}` otherwise: nothing published, a platform account, a visitor or an agent. `input`: `actor`.

  It is asked by every page of a person, so it reads once and no text.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Shared.Actor

  @impl true
  def run(input, deps \\ deps()) do
    case input[:actor] do
      %Actor{kind: :user, id: user_id} ->
        {:ok, deps.acceptances.pending(user_id, Map.keys(deps.platform_roles.roles()))}

      _ ->
        {:ok, nil}
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.LegalTexts)
end
