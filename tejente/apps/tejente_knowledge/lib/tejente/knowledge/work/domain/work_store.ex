defmodule Tejente.Knowledge.Work.Domain.WorkStore do
  @moduledoc "Work (request 17). Reads with a `Tx` lock the rows (ADR-017)."
  alias Tejente.Knowledge.Shared.Domain.Tx

  @type work :: Tejente.Knowledge.Work.Domain.Work.t()

  @doc "The work, or nil."
  @callback get(Tx.reader(), id :: String.t()) :: work() | nil

  @doc "The works among `ids` that exist, in no particular order (one read, for lists)."
  @callback get_many(Tx.reader(), ids :: [String.t()]) :: [work()]

  @doc """
  Work of the given areas, in the given states and linked to any of the given claims (`nil` = no filter), in
  creation order.
  """
  @callback list(Tx.reader(), %{
              optional(:areas) => [String.t()] | nil,
              optional(:states) => [atom()] | nil,
              optional(:claims) => [String.t()] | nil
            }) :: [work()]

  @doc """
  A light row of each work of the given areas, states and ids (`nil` = no filter), in no promised order
  (PF34). Its title and description are read only with `words?`.
  """
  @callback list_rows(Tx.reader(), %{
              optional(:areas) => [String.t()] | nil,
              optional(:states) => [atom()] | nil,
              optional(:ids) => [String.t()] | nil,
              optional(:words?) => boolean()
            }) :: [Tejente.Knowledge.Work.Domain.WorkRow.t()]

  @doc """
  How many works of each of the given areas are in one of `states`, in one read (DG15). An area with none
  has no entry.
  """
  @callback count_by_area(Tx.reader(), areas :: [String.t()], states :: [atom()]) :: %{
              String.t() => pos_integer()
            }

  @doc "Stores or replaces the work."
  @callback save(Tx.t(), work()) :: :ok
end
