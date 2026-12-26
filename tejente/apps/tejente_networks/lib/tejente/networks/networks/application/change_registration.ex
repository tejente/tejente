defmodule Tejente.Networks.Networks.Application.ChangeRegistration do
  @moduledoc """
  OR1, OR2: the instance account opens or closes the registration and changes its limits. `input`: `actor` and any
  of `open` and the limits of `Registration`. It cannot be opened while something it needs is missing:
  `{:error, {:not_ready, missing}}`. Answers as `GetRegistration`.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Networks.Networks.Application.{Permissions, Registrations}
  alias Tejente.Networks.Networks.Domain.Registration
  alias Tejente.Shared.Authorization

  @permission Permissions.fetch!("networks.registration.manage")

  @impl true
  def run(input, deps \\ deps()) do
    with :ok <- Authorization.authorize(input[:actor], @permission),
         do: deps.transaction.run(fn -> change(input, deps) end)
  end

  defp change(input, deps) do
    :ok = Registrations.lock(deps)
    current = deps.registration.get()

    with {:ok, next} <- Registration.change(current, input),
         :ok <- ready(current, next, deps),
         :ok <- deps.registration.save(next),
         do: {:ok, Registrations.view(deps, next)}
  end

  defp ready(%{open: false}, %{open: true}, deps) do
    case deps.registration_conditions.missing() do
      [] -> :ok
      missing -> {:error, {:not_ready, missing}}
    end
  end

  defp ready(_current, _next, _deps), do: :ok

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
