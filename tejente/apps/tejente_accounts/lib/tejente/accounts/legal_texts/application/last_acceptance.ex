defmodule Tejente.Accounts.LegalTexts.Application.LastAcceptance do
  @moduledoc "LT17: the newest acceptance of the signed-in person, or nil: only their own. `input`: `actor`."
  use Tejente.Shared.UseCase

  alias Tejente.Shared.Actor

  @impl true
  def run(input, deps \\ deps()) do
    case input[:actor] do
      %Actor{kind: :user, id: user_id} -> {:ok, deps.acceptances.latest(user_id)}
      _ -> {:ok, nil}
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.LegalTexts)
end
