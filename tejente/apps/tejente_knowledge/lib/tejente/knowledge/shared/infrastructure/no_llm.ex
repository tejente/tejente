defmodule Tejente.Knowledge.Shared.Infrastructure.NoLlm do
  @moduledoc "No language model configured (`TEJENTE_LLM_MODEL` empty): `explore` degrades and `ingest` takes only pre-extracted claims."
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.StructuredLlm

  @impl true
  def generate(_scope, _request), do: {:error, :llm_unavailable}
end
