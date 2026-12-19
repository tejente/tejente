defmodule Tejente.Knowledge.Handoffs.Application.Inbox do
  @moduledoc """
  HO2, HO4, HO11: the handoffs the actor sent or received, newest first. `cmd`: `handoff_id`,
  `pending_only`, `limit` (20, at most 50). `opts`: `key`, `key_id`, `available` (ids of the
  keys the actor offers). A superseded one is listed only to its sender; by `handoff_id`, to both sides.
  """
  alias Tejente.Knowledge.Handoffs.Application.Support
  alias Tejente.Knowledge.Handoffs.Domain.Handoff
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, opts \\ %{}) do
    Context.run(fn ->
      actor = Context.resolve!(d, actor_id)
      now = Context.now(d)
      key = Support.key(opts)

      handoffs =
        d.handoffs.list(d.scope)
        |> Enum.filter(
          &(Handoff.participant?(&1, actor) and not Handoff.expired?(&1, now) and
              (!cmd[:handoff_id] or &1.id == cmd.handoff_id) and
              listed?(&1, actor, cmd[:handoff_id]))
        )
        |> Enum.sort_by(&List.last(&1.messages).at, {:desc, DateTime})
        |> Enum.map(&Support.present(d, &1, actor, key, opts[:available] || []))
        |> Enum.filter(&(!cmd[:pending_only] or &1.pending))
        |> Enum.take(min(cmd[:limit] || 20, 50))

      %{handoffs: handoffs}
    end)
  end

  defp listed?(handoff, actor, asked_id),
    do: asked_id != nil or handoff.sender == actor.id or not Handoff.superseded?(handoff)
end
