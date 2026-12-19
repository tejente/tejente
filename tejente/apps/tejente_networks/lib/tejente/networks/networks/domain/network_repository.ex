defmodule Tejente.Networks.Networks.Domain.NetworkRepository do
  @moduledoc "Port for the Network aggregate (ADR-031)."
  alias Tejente.Networks.Networks.Domain.{Network, NetworkId}

  @callback save(Network.t()) :: :ok | {:error, term()}
  @callback search(NetworkId.t()) :: Network.t() | nil
  @doc "Every network, deleted ones included (tombstones), by id."
  @callback list() :: [Network.t()]
end
