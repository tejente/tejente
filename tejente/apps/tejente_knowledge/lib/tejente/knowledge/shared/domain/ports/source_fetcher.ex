defmodule Tejente.Knowledge.Shared.Domain.Ports.SourceFetcher do
  @moduledoc """
  Fetches a source location when `ingest` gets no file.
  """
  alias Tejente.Knowledge.Shared.Domain.Scope

  @doc "The content, or why it is unreachable."
  @callback fetch(Scope.t(), location :: String.t()) ::
              {:ok, %{content: binary(), media_type: String.t()}}
              | {:unreachable, reason :: String.t()}
end
