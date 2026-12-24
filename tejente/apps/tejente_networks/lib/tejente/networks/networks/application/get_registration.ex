defmodule Tejente.Networks.Networks.Application.GetRegistration do
  @moduledoc """
  OR1: the instance account reads the registration of the instance: whether it is open, its limits, what is
  missing for it (`missing`) and how many networks were born from it (`networks`). `input`: `actor`.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Networks.Networks.Application.{Permissions, Registrations}
  alias Tejente.Shared.Authorization

  @permission Permissions.fetch!("networks.registration.manage")

  @impl true
  def run(input, deps \\ deps()) do
    with :ok <- Authorization.authorize(input[:actor], @permission),
         do: {:ok, Registrations.view(deps, deps.registration.get())}
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
