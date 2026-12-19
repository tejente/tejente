defmodule Tejente.Knowledge.Shared.Infrastructure.ConfigAreaRegistry do
  @moduledoc """
  Areas of a network from its validated configuration (`NetworkConfig`).
  The composition root loads the network's settings into
  the `handle` of the scope, which production adapters otherwise ignore.
  """
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.AreaRegistry

  alias Tejente.Knowledge.Shared.Domain.NetworkConfig

  @impl true
  def get(%{handle: %NetworkConfig{areas: areas}}, id), do: Enum.find(areas, &(&1.id == id))

  @impl true
  def tree(%{handle: %NetworkConfig{areas: areas}}, nil), do: areas
  def tree(%{handle: %NetworkConfig{areas: areas}}, root), do: visit(areas, root)

  defp visit(areas, id) do
    case Enum.find(areas, &(&1.id == id)) do
      nil -> []
      area -> [area | Enum.flat_map(Enum.filter(areas, &(&1.parent == id)), &visit(areas, &1.id))]
    end
  end
end
