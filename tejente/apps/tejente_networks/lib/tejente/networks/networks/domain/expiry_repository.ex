defmodule Tejente.Networks.Networks.Domain.ExpiryRepository do
  @moduledoc "Port: the dates on which networks end. One for a network at most; those with none never end."
  alias Tejente.Networks.Networks.Domain.Expiry

  @callback get(network_id :: String.t()) :: Expiry.t() | nil
  @callback list() :: [Expiry.t()]
  @callback save(Expiry.t()) :: :ok
  @callback delete(network_id :: String.t()) :: :ok
end
