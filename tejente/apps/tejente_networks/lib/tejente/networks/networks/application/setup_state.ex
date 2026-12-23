defmodule Tejente.Networks.Networks.Application.SetupState do
  @moduledoc false
  # ON10: where the onboarding of the instance stands, derived from what is stored. Shared by `GetSetupState`
  # and by the two writes of the onboarding, which ask again holding `lock/1` inside their transaction.
  alias Tejente.Networks.Memberships.Domain.Invitation

  # one lock of the installation, taken like the one of an account: it only has to be the same for everybody
  @lock "onboarding-of-the-instance"

  @type t :: :no_network | {:needs_admin, %{id: String.t(), name: String.t()}} | :done

  @spec lock(map()) :: :ok
  def lock(deps), do: deps.account_lock.lock(@lock)

  @doc "Deleted networks count: exactly one network ever, active, with nobody in it and nobody invited."
  @spec read(map()) :: t()
  def read(deps) do
    case deps.repository.list() do
      [] -> :no_network
      [%{status: :active} = network] -> waiting(deps, network)
      _ -> :done
    end
  end

  defp waiting(deps, network) do
    id = network.id.value
    now = deps.clock.utc_now()

    if deps.memberships.list(id) == [] and
         not Enum.any?(deps.invitations.list(id), &Invitation.open?(&1, now)),
       do: {:needs_admin, %{id: id, name: network.name}},
       else: :done
  end
end
