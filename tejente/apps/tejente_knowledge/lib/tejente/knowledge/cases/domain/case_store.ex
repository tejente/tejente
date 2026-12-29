defmodule Tejente.Knowledge.Cases.Domain.CaseStore do
  @moduledoc "Cases (ADR-081). Reads with a `Tx` lock the rows (ADR-017)."
  alias Tejente.Knowledge.Shared.Domain.Tx

  @type stored_case :: Tejente.Knowledge.Cases.Domain.Case.t()

  @doc "The case, or nil."
  @callback get(Tx.reader(), id :: String.t()) :: stored_case() | nil

  @doc """
  Cases of the given areas (`nil` = every area) and states (`nil` = every state), in creation order.
  `workflow_id` and `version` leave those of one workflow and of one of its versions. `period` leaves those
  that may hold something of it: every open one, and the ended ones that did not end before `since` nor were
  born after `until` (one with no instant stays). `limit` cuts the list after that many.
  """
  @callback list(Tx.reader(), %{
              optional(:areas) => [String.t()] | nil,
              optional(:states) => [atom()] | nil,
              optional(:workflow_id) => String.t() | nil,
              optional(:version) => pos_integer() | nil,
              optional(:period) => %{since: DateTime.t(), until: DateTime.t()} | nil,
              optional(:limit) => pos_integer() | nil
            }) :: [stored_case()]

  @doc "The cases among `ids` that exist, in no particular order (one read, for lists)."
  @callback get_many(Tx.reader(), ids :: [String.t()]) :: [stored_case()]

  @doc "A light row of each case of the given areas and states (`nil` = no filter), in no promised order (PF34)."
  @callback list_rows(Tx.reader(), %{
              optional(:areas) => [String.t()] | nil,
              optional(:states) => [atom()] | nil
            }) :: [Tejente.Knowledge.Cases.Domain.CaseRow.t()]

  @doc "Stores or replaces the case."
  @callback save(Tx.t(), stored_case()) :: :ok
end
