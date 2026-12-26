defmodule Tejente.Knowledge.Follows.Application.GetFollow do
  @moduledoc """
  workflow subscription (WF39, WF40): one subscription of the person, by `id`; the phases a later version no
  longer has are marked `gone_phases`. With `events` (and `request_id`) it replaces the whole list.
  """
  alias Tejente.Knowledge.Follows.Application.Support
  alias Tejente.Knowledge.Follows.Domain.Follow
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> get(d, actor_id, cmd) end)

  defp get(d, actor_id, cmd) do
    actor = Context.resolve!(d, actor_id)

    if Map.has_key?(cmd, :events),
      do: replace(d, actor, cmd),
      else: Support.view(d, actor, Support.mine!(d, actor, cmd[:id], d.scope))
  end

  defp replace(d, actor, cmd) do
    :ok = Context.writable!(d)
    key = Context.idempotency_key("workflow_subscription", cmd.request_id)

    case d.idempotency.get(d.scope, key) do
      nil -> replace_new(d, actor, cmd, key)
      previous -> previous
    end
  end

  defp replace_new(d, actor, cmd, key) do
    seen = Support.mine!(d, actor, cmd[:id], d.scope)
    entries = Support.entries!(d, seen.workflow_id, cmd.events)

    d.uow.in_area(d.scope, seen.area, fn tx ->
      follow = d |> Support.mine!(actor, seen.id, tx) |> Follow.replace(entries, Context.now(d))
      :ok = d.follows.save(tx, follow)
      result = Support.view(d, actor, follow)
      :ok = d.idempotency.save(tx, key, result)
      result
    end)
  end
end
