defmodule Tejente.Knowledge.Handoffs.Application.PendingHandoffs do
  @moduledoc "HO8: how many handoffs wait for this key."
  alias Tejente.Knowledge.Handoffs.Application.Inbox
  alias Tejente.Knowledge.Shared.Application.Deps
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, _cmd, opts \\ %{}) do
    with {:ok, %{handoffs: handoffs}} <-
           Inbox.run(d, actor_id, %{pending_only: true, limit: 50}, opts),
         do: {:ok, %{pending: length(handoffs)}}
  end
end
