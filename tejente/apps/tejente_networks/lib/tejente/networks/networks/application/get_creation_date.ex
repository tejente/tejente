defmodule Tejente.Networks.Networks.Application.GetCreationDate do
  @moduledoc """
  OG4: when the network was created, which the aggregate does not keep, or nil for one that does not exist.
  `input`: `network`. Asked by the edge for a member it already resolved, as `ResolveMember`.
  """
  alias Tejente.Networks.Networks.Application.Lifecycle

  @spec run(map(), map()) :: {:ok, DateTime.t() | nil}
  def run(input, deps \\ deps()) do
    case Lifecycle.parse_id(input[:network]) do
      {:ok, id} -> {:ok, deps.repository.created_at(id)}
      _ -> {:ok, nil}
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
