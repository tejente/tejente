defmodule Tejente.Knowledge.Shared.Application.PurgeNetwork do
  @moduledoc """
  TN10: when the `networks` context deletes a network, Knowledge removes every
  row and vault file of it. The rows go in one transaction; the vault, which is
  not transactional, is purged after, never while a transaction holds locks
  (ADR-009). Safe to repeat: the event is delivered at least once.
  """
  alias Tejente.Knowledge.Shared.Application.Deps

  @spec run(Deps.t()) :: :ok
  def run(%Deps{} = d) do
    :ok = d.network_data.purge(d.scope)
    if d.vault, do: :ok = d.vault.purge(d.scope)
    :ok
  end
end
