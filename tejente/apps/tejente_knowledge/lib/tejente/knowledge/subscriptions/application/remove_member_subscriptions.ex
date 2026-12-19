defmodule Tejente.Knowledge.Subscriptions.Application.RemoveMemberSubscriptions do
  @moduledoc """
  remove_member_subscriptions (MB3): when a member leaves a network their subscriptions stop at once, so no
  notice is prepared for someone who can no longer read the network. Idempotent (the event is delivered
  at least once). Returns `{:ok, %{removed: n}}`.
  """
  alias Tejente.Knowledge.Shared.Application.Deps

  @spec run(Deps.t(), String.t()) :: {:ok, %{removed: non_neg_integer()}}
  def run(%Deps{} = d, actor_id) do
    removed = d.uow.in_areas(d.scope, [], &d.subscriptions.remove_for_recipient(&1, actor_id))
    {:ok, %{removed: removed}}
  end
end
