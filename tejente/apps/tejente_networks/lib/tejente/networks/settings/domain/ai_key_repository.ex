defmodule Tejente.Networks.Settings.Domain.AiKeyRepository do
  @moduledoc "Port for the OpenRouter key of a network: at most one row per network."
  alias Tejente.Networks.Settings.Domain.AiKey

  @callback get(network_id :: String.t()) :: AiKey.t() | nil
  @doc "The networks that have one."
  @callback networks() :: [network_id :: String.t()]
  @doc "Those whose key fails now (AIK4)."
  @callback failing() :: [network_id :: String.t()]
  @doc "Inserts or replaces the row of the network; a saved row has no failure."
  @callback save(AiKey.t()) :: :ok
  @callback delete(network_id :: String.t()) :: :ok
  @doc """
  Keeps since when and why it fails, unless the row was saved again since `revision`. The same reason again
  changes nothing.
  """
  @callback mark_failed(
              String.t(),
              revision :: DateTime.t(),
              at :: DateTime.t(),
              reason :: String.t()
            ) :: :ok
  @doc "Forgets the failure, unless the row was saved again since `revision`."
  @callback clear_failure(String.t(), revision :: DateTime.t()) :: :ok
end
