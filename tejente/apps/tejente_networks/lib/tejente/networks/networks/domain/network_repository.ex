defmodule Tejente.Networks.Networks.Domain.NetworkRepository do
  @moduledoc "Port for the Network aggregate (ADR-031)."
  alias Tejente.Networks.Networks.Domain.{Network, NetworkId}

  @doc "Stores a new network, or the name and status of one that exists."
  @callback save(Network.t()) :: :ok | {:error, term()}
  @doc "Records when the onboarding of the network ended (ON19), only if it has not yet."
  @callback end_onboarding(NetworkId.t(), DateTime.t()) :: :ok
  @doc "Records whether the network must have an OpenRouter key of its own (AIK6)."
  @callback require_ai_key(NetworkId.t(), boolean()) :: :ok
  @callback search(NetworkId.t()) :: Network.t() | nil
  @doc "When the network was first stored (OG4), or nil for one that does not exist."
  @callback created_at(NetworkId.t()) :: DateTime.t() | nil
  @doc """
  As `search/1`, holding the row until the transaction ends: a suspension or a deletion of the network waits,
  and one under way is seen.
  """
  @callback lock(NetworkId.t()) :: Network.t() | nil
  @doc "Every network, deleted ones included (tombstones), by id."
  @callback list() :: [Network.t()]
end
