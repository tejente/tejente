defmodule Tejente.Networks.Networks.Application.Registrations do
  @moduledoc false
  # What the use cases of open registration share (OR1–OR4, OR16–OR18).

  # one lock of the installation, taken like the one of an account: it only has to be the same for everybody
  @lock "open-registration"

  @doc "Holds, until the transaction ends, the lock under which it is changed and its networks are counted."
  def lock(deps), do: deps.account_lock.lock(@lock)

  @doc "OR2: open, and with everything it needs still there."
  def open?(deps),
    do: deps.registration.get().open and deps.registration_conditions.missing() == []

  @doc "The networks born from it that exist."
  def networks(deps),
    do: Enum.filter(deps.repository.list(), &(&1.origin == :open and &1.status != :deleted))

  @doc "OR4, OR18: no more networks now: the maximum, or the monthly cap while they are born with credit."
  def full?(deps, networks) do
    registration = deps.registration.get()

    length(networks) >= registration.max_networks or
      (registration.ai_payment == :instance_credit and capped?(registration, spent(deps)))
  end

  def view(deps, registration) do
    spent = spent(deps)

    registration
    |> Map.from_struct()
    |> Map.merge(%{
      missing: deps.registration_conditions.missing(),
      networks: length(networks(deps)),
      ai_spent: spent,
      ai_left: spent && Decimal.max(Decimal.sub(registration.ai_monthly_cap_usd, spent), 0),
      ai_cap_reached: capped?(registration, spent)
    })
  end

  # what the credits spent in this UTC month, or nil when it cannot be read
  defp spent(deps) do
    month = deps.clock.utc_now() |> DateTime.to_date() |> Date.beginning_of_month()

    case deps.ai_spend.month_spent(month) do
      {:ok, spent} -> spent
      :unavailable -> nil
    end
  end

  # not knowing what was spent is not having anything left
  defp capped?(_registration, nil), do: true

  defp capped?(registration, spent),
    do: Decimal.compare(spent, registration.ai_monthly_cap_usd) != :lt
end
