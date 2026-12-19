defmodule Tejente.Knowledge.Shared.Domain.Ports.AreaRegistry do
  @moduledoc """
  Areas of the network with their effective policy, merged with ancestors. Loaded from the network settings
  (ADR-031).
  """
  alias Tejente.Knowledge.Shared.Domain.Scope

  @type area :: map()

  @doc "The area, or nil."
  @callback get(Scope.t(), id :: String.t()) :: area() | nil

  @doc "`root` and its descendants, or every area when `root` is nil."
  @callback tree(Scope.t(), root :: String.t() | nil) :: [area()]
end
