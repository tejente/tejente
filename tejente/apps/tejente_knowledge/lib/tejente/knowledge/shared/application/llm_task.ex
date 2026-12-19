defmodule Tejente.Knowledge.Shared.Application.LlmTask do
  @moduledoc """
  A call to the language model (ADR-013). The core never trusts
  the output: `parse/2` validates the raw JSON (string keys) and returns `nil`
  when it does not fit. Prompt text is pinned byte for byte by the test fixtures.
  """
  @callback version() :: String.t()
  @callback system() :: String.t()
  @callback schema() :: map()
  @callback examples() :: [map()] | nil
  @callback prompt(input :: map()) :: String.t()
  @callback parse(raw :: term(), input :: map()) :: term() | nil

  @doc "Inputs and outputs as camelCase JSON, the shape of the test fixtures."
  @callback input_from_json(map()) :: map()
  @callback output_to_json(term()) :: term()
end
