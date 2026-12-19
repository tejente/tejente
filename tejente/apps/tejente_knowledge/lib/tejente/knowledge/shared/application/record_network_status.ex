defmodule Tejente.Knowledge.Shared.Application.RecordNetworkStatus do
  @moduledoc """
  Keeps the local projection of a network's status (TN5), driven by the
  `networks` context's events through `NetworkStatusSubscriber`. Idempotent
  (at-least-once delivery), and `:deleted` is final: a late event never brings
  a deleted network back.
  """
  alias Tejente.Knowledge.Shared.Application.Deps

  @spec run(Deps.t(), :active | :suspended | :deleted) :: :ok
  def run(%Deps{} = d, status) when status in [:active, :suspended, :deleted] do
    case d.network_status.status(d.scope) do
      :deleted -> :ok
      ^status -> :ok
      _other -> d.network_status.record(d.scope, status)
    end
  end
end
