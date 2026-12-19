defmodule Tejente.Knowledge.Shared.Domain.Ports.Notifier do
  @moduledoc """
  Delivers one digest to a recipient (ADR-009/026). Grouping and
  dedupe happen in the core; a failure keeps the notices pending.
  """
  alias Tejente.Knowledge.Shared.Domain.Scope

  @type notice :: %{subject: String.t(), items: [%{event: map(), summary: String.t()}]}

  @doc "Delivers the digest."
  @callback deliver(Scope.t(), recipient :: String.t(), notice()) :: :ok | {:error, term()}
end
