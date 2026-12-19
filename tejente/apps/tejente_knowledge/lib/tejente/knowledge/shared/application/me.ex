defmodule Tejente.Knowledge.Shared.Application.Me do
  @moduledoc """
  The caller in this network (WB1): who it is, its domain roles and the areas where it can decide
  (owner, or by delegation), so the web can show the member in its header and only the buttons that
  will work. Read-only; the use cases still authorize every action.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, _opts \\ %{}), do: Context.run(fn -> me(d, actor_id) end)

  defp me(d, actor_id) do
    actor = Context.resolve!(d, actor_id)

    decides =
      for area <- d.areas.tree(d.scope, nil),
          d.access.can_decide?(d.scope, actor, area.id, "approve"),
          do: area.id

    %{id: actor.id, kind: actor.kind, roles: actor.roles, decides: decides}
  end
end
