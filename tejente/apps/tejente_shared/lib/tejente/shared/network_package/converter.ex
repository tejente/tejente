defmodule Tejente.Shared.NetworkPackage.Converter do
  @moduledoc """
  Takes a package of one format to the next (NP16, ADR-161). Pure: it says which collections the earlier format
  had, which of them make each one of the next, and what a line of one is in the other. It runs on lines that
  somebody else wrote, already decoded with the limits of a package: it makes no atom of them, and what it
  returns is held to the same limits.
  """

  @doc "The format it reads; what it makes is of the next one."
  @callback from() :: non_neg_integer()

  @doc "The collections of `from/0`, given those of the next format."
  @callback previous([String.t()]) :: [String.t()]

  @doc "The collections of `from/0` whose lines make `collection` of the next format; none for a new one."
  @callback sources(collection :: String.t()) :: [String.t()]

  @doc "What `line` of `source` is in `target`, or nil to leave it out."
  @callback line(source :: String.t(), target :: String.t(), line :: map()) :: map() | nil
end
