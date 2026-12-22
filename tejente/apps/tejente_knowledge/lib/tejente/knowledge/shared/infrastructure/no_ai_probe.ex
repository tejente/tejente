defmodule Tejente.Knowledge.Shared.Infrastructure.NoAiProbe do
  @moduledoc "An installation with local adapters (development, tests) calls no external model."
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.AiProbe

  @impl true
  def probe(_model), do: :disabled
end
