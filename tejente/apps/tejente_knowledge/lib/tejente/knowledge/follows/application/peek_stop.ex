defmodule Tejente.Knowledge.Follows.Application.PeekStop do
  @moduledoc """
  What the page of the link of a mail shows before anything is done (WF53, ADR-125). No actor: the link is the
  way in. `cmd`: `id`. Returns `{:ok, %{workflow: name | nil}}`; the name only while the person of the
  subscription still sees the workflow (WF5). It changes nothing. A network that is not active and a
  subscription that is not there answer the same `not_found`.
  """
  alias Tejente.Knowledge.Follows.Application.Support
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, cmd, _opts \\ %{}),
    do:
      Context.run(fn ->
        follow = Support.linked!(d, cmd[:id], d.scope)
        actor = Context.resolve(d, follow.recipient)

        name =
          if actor && Support.seen?(d, actor, follow, d.scope),
            do: Support.view(d, actor, follow).workflow

        %{workflow: name}
      end)
end
