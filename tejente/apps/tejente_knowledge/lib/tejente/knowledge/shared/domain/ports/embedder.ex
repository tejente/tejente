defmodule Tejente.Knowledge.Shared.Domain.Ports.Embedder do
  @moduledoc """
  Turns texts into vectors (ADR-013/019/027). One model per
  instance. Never called while locks are held (ADR-009).
  """
  alias Tejente.Knowledge.Shared.Domain.Scope

  @doc "Name and version of the model."
  @callback model(Scope.t()) :: String.t()

  @doc "One vector per text, in order; `input` says whether texts are questions or content."
  @callback embed(Scope.t(), texts :: [String.t()], input :: :query | :document) ::
              {:ok, [[float()]]} | {:error, term()}
end
