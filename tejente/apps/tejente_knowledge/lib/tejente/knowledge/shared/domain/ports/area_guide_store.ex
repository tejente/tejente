defmodule Tejente.Knowledge.Shared.Domain.Ports.AreaGuideStore do
  @moduledoc """
  Examples of an area used by extraction (ADR-015/021).
  """
  alias Tejente.Knowledge.Shared.Domain.{Scope, Tx}

  @type example :: map()

  @doc "Adds an example."
  @callback add_example(Tx.t(), area :: String.t(), example()) :: :ok

  @doc "Up to `k` examples of the area, oldest first."
  @callback similar(Scope.t(), area :: String.t(), text :: String.t(), k :: pos_integer()) :: [
              example()
            ]
end
