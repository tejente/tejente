defmodule Tejente.Networks.Networks.Application.GetLifetime do
  @moduledoc """
  OR12: the days a network created now lasts, 0 for no end. Anybody may ask: the first step of the sign-up says it.
  """
  use Tejente.Shared.UseCase

  @impl true
  def run(_input, deps \\ deps()), do: {:ok, deps.registration.get().days}

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
