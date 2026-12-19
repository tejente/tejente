defmodule Tejente.Knowledge.Shared.Infrastructure.SystemClock do
  @moduledoc "Production clock of the core: UTC, to the millisecond (as a JavaScript `Date`)."
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.Clock

  @impl true
  def now(_scope), do: DateTime.utc_now() |> DateTime.truncate(:millisecond)
end
