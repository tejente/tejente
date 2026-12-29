defmodule Tejente.Knowledge.Pending.Application.PendingHandoffs do
  @moduledoc """
  HO8: how many handoffs wait for this key, those `pending` tells of: one about something the actor does not
  see, or the assignment of a work another key holds, is not counted. One that `pending` tells inside another
  item (PN6) is. `opts`: `key`, `key_id` and `available` (HO4).
  """
  alias Tejente.Knowledge.Pending.Application.Sources.Handoff
  alias Tejente.Knowledge.Pending.Application.Trays
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, _cmd, opts \\ %{}) do
    Context.run(fn ->
      # who may ask is for the caller to say: no other source is read
      q = Trays.query(d, actor_id, Map.put(opts, :permissions, [Handoff.permission()]))
      %{pending: length(Handoff.waiting(d, q, Handoff.all(d, q)))}
    end)
  end
end
