defmodule Tejente.Accounts.LegalTexts.Application.AcceptLegalTexts do
  @moduledoc """
  LT16: a signed-in person accepts the publication in force, for their own account. `input`: `actor`, and what
  they were shown, as the server worked it out: `number`, `hash` and `locale`.

  `:ok`, also when it was accepted before (the first date stays); `{:error, {:stale, number}}` when `number` is in
  force and not what they saw (nil with nothing published); `{:error, {:forbidden, :person}}` for who is not a
  signed-in person.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Accounts.LegalTexts.Domain.Acceptance
  alias Tejente.Shared.Actor

  @impl true
  def run(input, deps \\ deps()) do
    with %Actor{kind: :user, id: user_id} <- input[:actor],
         :ok <- in_force(deps, input[:number]) do
      deps.acceptances.add(Acceptance.new(user_id, input, deps.clock.utc_now()))
    else
      {:error, _} = error -> error
      _ -> {:error, {:forbidden, :person}}
    end
  end

  defp in_force(deps, seen) do
    case deps.repository.latest() do
      %{number: ^seen} -> :ok
      %{number: number} -> {:error, {:stale, number}}
      nil -> {:error, {:stale, nil}}
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.LegalTexts)
end
