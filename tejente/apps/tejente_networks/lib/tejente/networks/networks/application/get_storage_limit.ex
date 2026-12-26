defmodule Tejente.Networks.Networks.Application.GetStorageLimit do
  @moduledoc """
  OR10: the most bytes of files a network may keep: the setting of the instance for the ones born from open
  registration, as it is now, and nil (no limit) for the rest. Only for the system actor. `input`: `actor`, `network`.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Networks.Networks.Domain.NetworkId

  @impl true
  def run(input, deps \\ deps())

  def run(%{actor: %{kind: :system}, network: network}, deps) do
    with {:ok, id} <- NetworkId.new(network),
         %{origin: :open} <- deps.repository.search(id) do
      {:ok, deps.registration.get().storage_mb * 1_000_000}
    else
      _ -> {:ok, nil}
    end
  end

  def run(_input, _deps), do: {:error, {:forbidden, :system}}

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
