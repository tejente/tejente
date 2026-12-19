defmodule Tejente.Knowledge.Gaps.Domain.GapStore do
  @moduledoc """
  Gaps (ADR-008). Reads with a `Tx` lock the rows (ADR-017).
  """
  alias Tejente.Knowledge.Shared.Domain.Tx

  @type gap :: Tejente.Knowledge.Gaps.Domain.Gap.t()
  @type filter :: %{
          optional(:area) => String.t() | nil,
          optional(:states) => [atom()],
          optional(:proposal) => String.t()
        }

  @doc "The gap, or nil."
  @callback get(Tx.reader(), id :: String.t()) :: gap() | nil

  @doc "Gaps matching the filter, in insertion order."
  @callback list(Tx.reader(), filter()) :: [gap()]

  @doc "Stores or replaces the gap."
  @callback save(Tx.t(), gap()) :: :ok
end
