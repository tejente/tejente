defmodule Tejente.Networks.Settings.Domain.AiCreditRepository do
  @moduledoc "Port for the AI credit of a network (AIK7): at most one row per network."
  alias Tejente.Networks.Settings.Domain.AiCredit

  @callback get(network_id :: String.t()) :: AiCredit.t() | nil
  @doc "Every credit there is, by network."
  @callback list() :: [AiCredit.t()]
  @doc "Inserts or replaces the credit of the network."
  @callback save(AiCredit.t()) :: :ok
  @callback delete(network_id :: String.t()) :: :ok
end
