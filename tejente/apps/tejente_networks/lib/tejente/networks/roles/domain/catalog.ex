defmodule Tejente.Networks.Roles.Domain.Catalog do
  @moduledoc """
  RO3: whether the roles asked for are in a network's catalog. The use cases that give a role to a person or
  an area ask it with the catalog read from the port; `missing/2` is pure.
  """
  alias Tejente.Networks.Roles.Domain.Role

  @doc "The roles of `wanted` (ids) the catalog does not have, once each, in the order asked."
  @spec missing([Role.t()], [String.t()]) :: [String.t()]
  def missing(catalog, wanted) do
    known = MapSet.new(catalog, & &1.id)
    wanted |> Enum.uniq() |> Enum.reject(&MapSet.member?(known, &1))
  end

  @doc """
  `:ok`, `{:error, {:role_not_in_catalog, roles}}`, or `{:error, {:role_archived, roles}}`: an archived role
  is in the catalog but cannot be given (RP8).
  """
  @spec ensure(map(), String.t(), [term()]) ::
          :ok
          | {:error, {:role_not_in_catalog, [String.t()]}}
          | {:error, {:role_archived, [String.t()]}}
  def ensure(deps, network_id, wanted) do
    case Enum.filter(wanted, &is_binary/1) do
      [] -> :ok
      wanted -> grantable(deps.roles.list(network_id), wanted)
    end
  end

  defp grantable(catalog, wanted) do
    archived = MapSet.new(for r <- catalog, r.state == :archived, do: r.id)

    case {missing(catalog, wanted), wanted |> Enum.uniq() |> Enum.filter(&(&1 in archived))} do
      {[], []} -> :ok
      {[], archived} -> {:error, {:role_archived, archived}}
      {absent, _} -> {:error, {:role_not_in_catalog, absent}}
    end
  end
end
