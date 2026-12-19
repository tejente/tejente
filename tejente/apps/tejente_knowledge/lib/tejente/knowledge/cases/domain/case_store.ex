defmodule Tejente.Knowledge.Cases.Domain.CaseStore do
  @moduledoc "Cases (ADR-081). Reads with a `Tx` lock the rows (ADR-017)."
  alias Tejente.Knowledge.Shared.Domain.Tx

  @type stored_case :: Tejente.Knowledge.Cases.Domain.Case.t()

  @doc "The case, or nil."
  @callback get(Tx.reader(), id :: String.t()) :: stored_case() | nil

  @doc "Cases of the given areas (`nil` = every area) and states (`nil` = every state), in creation order."
  @callback list(Tx.reader(), %{
              optional(:areas) => [String.t()] | nil,
              optional(:states) => [atom()] | nil
            }) :: [stored_case()]

  @doc "Stores or replaces the case."
  @callback save(Tx.t(), stored_case()) :: :ok
end
