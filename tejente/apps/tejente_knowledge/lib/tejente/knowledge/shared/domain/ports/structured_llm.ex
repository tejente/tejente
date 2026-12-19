defmodule Tejente.Knowledge.Shared.Domain.Ports.StructuredLlm do
  @moduledoc """
  Structured generation (ADR-013). Provider, model and key
  come from the network settings. The core validates every output again.
  """
  alias Tejente.Knowledge.Shared.Domain.Scope

  @type request :: %{
          optional(:system) => String.t(),
          :prompt => String.t(),
          :schema => map(),
          optional(:examples) => [term()]
        }

  @doc "Output for the schema, or an error."
  @callback generate(Scope.t(), request()) :: {:ok, term()} | {:error, term()}
end
