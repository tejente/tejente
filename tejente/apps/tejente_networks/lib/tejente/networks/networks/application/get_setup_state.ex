defmodule Tejente.Networks.Networks.Application.GetSetupState do
  @moduledoc """
  ON10: whether the installation has no network yet, has its first one waiting for an administrator, or is
  set up. Nothing is stored for it. `input`: `actor` (who may list networks).
  """
  use Tejente.Shared.UseCase

  alias Tejente.Networks.Networks.Application.{Permissions, SetupState}
  alias Tejente.Shared.Authorization

  @permission Permissions.fetch!("networks.network.list")

  @impl true
  def run(input, deps \\ deps()) do
    with :ok <- Authorization.authorize(input[:actor], @permission),
         do: {:ok, SetupState.read(deps)}
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
