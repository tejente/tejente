defmodule Tejente.Knowledge.Gaps.Domain.GapStore do
  @moduledoc """
  Gaps (ADR-008). Reads with a `Tx` lock the rows (ADR-017).
  """
  alias Tejente.Knowledge.Shared.Domain.Tx

  @type gap :: Tejente.Knowledge.Gaps.Domain.Gap.t()
  @type filter :: %{
          optional(:area) => String.t() | nil,
          # several areas at once; `[]` matches nothing, without a read
          optional(:areas) => [String.t()],
          optional(:states) => [atom()],
          optional(:proposal) => String.t(),
          optional(:vector) => boolean()
        }

  @doc "The gap, or nil."
  @callback get(Tx.reader(), id :: String.t()) :: gap() | nil

  @doc "Gaps in the order of `ids`, unknown ids skipped (one read, for lists)."
  @callback get_many(Tx.reader(), ids :: [String.t()]) :: [gap()]

  @doc """
  Gaps matching the filter, in insertion order. `vector: false` leaves their vector out (`nil`): it is most of
  what a gap weighs, and only who compares meanings needs it.
  """
  @callback list(Tx.reader(), filter()) :: [gap()]

  @doc """
  How many gaps each of `areas` has in each of `states`, sorted by area and state, and how many of them its
  owner declared (`Gap.origin/1`), so a read can count them without loading any.
  """
  @callback count_by_area(Tx.reader(), areas :: [String.t()], states :: [atom()]) :: [
              %{
                area: String.t(),
                state: atom(),
                count: pos_integer(),
                declared: non_neg_integer()
              }
            ]

  @doc "Stores or replaces the gap."
  @callback save(Tx.t(), gap()) :: :ok
end
