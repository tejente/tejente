defmodule Tejente.Knowledge.Shared.Infrastructure.PatternDetector do
  @moduledoc "Forbidden data by pattern (`ForbiddenPatterns`), as the `ForbiddenDataDetector` port."
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.ForbiddenDataDetector

  alias Tejente.Knowledge.Shared.Domain.ForbiddenPatterns

  @impl true
  def detect(text, rules), do: ForbiddenPatterns.detect(text, rules)
end
