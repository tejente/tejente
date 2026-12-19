defmodule Tejente.Knowledge.Shared.Domain.Ports.ForbiddenDataDetector do
  @moduledoc """
  Finds forbidden data (`email`, `phone`, `national_id`, `/pattern/`) in a text
  (ADR-005/025).
  """

  @doc "Every match, with the rule that found it."
  @callback detect(text :: String.t(), rules :: [String.t()]) :: [
              %{rule: String.t(), match: String.t()}
            ]
end
