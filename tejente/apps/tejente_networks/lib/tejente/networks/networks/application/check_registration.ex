defmodule Tejente.Networks.Networks.Application.CheckRegistration do
  @moduledoc """
  OR1, OR2, OR4: whether a stranger may register now: `:open`, `:closed` or `:full` when no more networks fit.
  Anybody may ask: it is what the first page shows.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Networks.Networks.Application.Registrations

  @impl true
  def run(_input, deps \\ deps()) do
    cond do
      not Registrations.open?(deps) -> {:ok, :closed}
      Registrations.full?(deps, Registrations.networks(deps)) -> {:ok, :full}
      true -> {:ok, :open}
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
