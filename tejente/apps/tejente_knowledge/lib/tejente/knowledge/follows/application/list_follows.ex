defmodule Tejente.Knowledge.Follows.Application.ListFollows do
  @moduledoc """
  workflow subscriptions (WF39, WF40): the subscriptions of the person, never of another, of the workflows
  they still see. Returns `{:ok, %{subscriptions: [..]}}`.
  """
  alias Tejente.Knowledge.Follows.Application.Support
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, _cmd, _opts \\ %{}) do
    Context.run(fn ->
      actor = Context.resolve!(d, actor_id)

      follows =
        d.scope
        |> d.follows.for_recipient(actor.id)
        |> Enum.filter(&Support.seen?(d, actor, &1, d.scope))

      %{subscriptions: Enum.map(follows, &Support.view(d, actor, &1))}
    end)
  end
end
