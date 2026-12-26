defmodule Tejente.Knowledge.Follows.Application.Stop do
  @moduledoc """
  Ends the subscription of the link of a mail (WF53, ADR-125), and only that. No actor: the link is the way in,
  and it works while the subscription lives. `cmd`: `id`. Returns `{:ok, %{removed: true}}`; a network that is
  not active and a subscription that is not there answer the same `not_found`.
  """
  alias Tejente.Knowledge.Follows.Application.Support
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, cmd, _opts \\ %{}),
    do:
      Context.run(fn ->
        seen = Support.linked!(d, cmd[:id], d.scope)

        d.uow.in_area(d.scope, seen.area, fn tx ->
          follow = Support.linked!(d, seen.id, tx)
          :ok = d.follows.remove(tx, follow.id)
          %{removed: true}
        end)
      end)
end
