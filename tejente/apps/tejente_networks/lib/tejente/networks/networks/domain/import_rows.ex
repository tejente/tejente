defmodule Tejente.Networks.Networks.Domain.ImportRows do
  @moduledoc "The rows of `networks` of a package (`PackageTables`), checked and written (ADR-158)."

  @callback collections() :: [String.t()]

  @doc "Why the rows of the package of `network` cannot be taken, or `:ok`. Nothing is written (NI3)."
  @callback check(network :: String.t(), %{String.t() => [map()]}) :: :ok | {:error, String.t()}

  @doc """
  Writes, in the transaction of the caller, everything but the row of the network, the members and the members
  who wait, under the id `network`.
  """
  @callback write(network :: String.t(), %{String.t() => [map()]}) :: :ok

  @doc "Keeps the members of an imported network who wait to be invited."
  @callback await(network :: String.t(), [map()]) :: :ok
end
