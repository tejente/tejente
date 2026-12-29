defmodule Tejente.Knowledge.ExternalSystems.Domain.PhaseSigner do
  @moduledoc "Signs what the code of a phase names (ADR-143), with a key of the server used for nothing else."

  @callback mac(material :: binary()) :: binary()
end
