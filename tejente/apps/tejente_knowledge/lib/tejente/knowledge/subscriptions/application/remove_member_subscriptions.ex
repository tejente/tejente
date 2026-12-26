defmodule Tejente.Knowledge.Subscriptions.Application.RemoveMemberSubscriptions do
  @moduledoc """
  remove_member_subscriptions (MB3): when a member leaves a network their subscriptions stop at once, so no
  notice is prepared for someone who can no longer read the network. Idempotent (the event is delivered
  at least once). Their workflow subscriptions and what waited to be sent go too (ADR-125).
  Returns `{:ok, %{removed: n}}`. The subscriptions of a deleted network went with it (TN13).
  """
  alias Tejente.Knowledge.Shared.Application.Deps

  @spec run(Deps.t(), String.t()) :: {:ok, %{removed: non_neg_integer()}}
  def run(%Deps{} = d, actor_id) do
    if d.network_status.status(d.scope) == :deleted do
      {:ok, %{removed: 0}}
    else
      removed =
        d.uow.in_areas(d.scope, [], fn tx ->
          :ok = d.follows.remove_for_recipient(tx, actor_id)
          d.subscriptions.remove_for_recipient(tx, actor_id)
        end)

      {:ok, %{removed: removed}}
    end
  end
end
