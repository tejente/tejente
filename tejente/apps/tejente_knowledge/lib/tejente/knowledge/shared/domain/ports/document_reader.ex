defmodule Tejente.Knowledge.Shared.Domain.Ports.DocumentReader do
  @moduledoc """
  Turns a file into text sections (ADR-015/026).
  """

  @doc "The sections, or why the format is refused."
  @callback read(content :: binary(), media_type :: String.t()) ::
              {:ok,
               [
                 %{
                   optional(:title) => String.t(),
                   optional(:page) => pos_integer(),
                   text: String.t()
                 }
               ]}
              | {:error, term()}
end
