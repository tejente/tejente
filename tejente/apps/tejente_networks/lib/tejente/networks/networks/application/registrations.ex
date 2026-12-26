defmodule Tejente.Networks.Networks.Application.Registrations do
  @moduledoc false
  # What the use cases of open registration share (OR1–OR4).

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

  def full?(deps, networks), do: length(networks) >= deps.registration.get().max_networks

  def view(deps, registration) do
    registration
    |> Map.from_struct()
    |> Map.merge(%{
      missing: deps.registration_conditions.missing(),
      networks: length(networks(deps))
    })
  end
end
