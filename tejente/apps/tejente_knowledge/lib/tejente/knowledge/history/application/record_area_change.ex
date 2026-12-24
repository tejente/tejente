defmodule Tejente.Knowledge.History.Application.RecordAreaChange do
  @moduledoc """
  record_area_change (AR3): a network admin changed an area (`created`, `updated`, `retired`): the change
  enters that area's history, so owners can see when the rules changed and who changed them. Nothing already
  published is re-evaluated: a policy change rules from now on. Idempotent per `(area, change, at)` is not
  needed: the history is an audit trail and the subscriber's redelivery is rare; a repeat is harmless.
  A deleted network has no history to add to (TN13).
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}

  @types %{
    "created" => "AreaCreated",
    "updated" => "AreaPolicyChanged",
    "retired" => "AreaRetired"
  }

  @spec run(Deps.t(), map()) :: :ok
  def run(%Deps{} = d, %{area: area, change: change, actor: actor}) do
    unless d.network_status.status(d.scope) == :deleted, do: record(d, area, change, actor)
    :ok
  end

  defp record(d, area, change, actor) do
    ctx = Context.new(d, Context.scheduler())

    d.uow.in_area(d.scope, area, fn tx ->
      Context.emit(ctx, tx, Map.fetch!(@types, change), "area:#{area}", area, %{by: actor})
    end)
  end
end
