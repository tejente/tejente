defmodule Tejente.Knowledge.Workflows.Application.Get do
  @moduledoc """
  workflow get (WF1, WF5): one template, by `id` or by `area`. It serves the approved version; the
  one that waits only to its author and to who approves. What the actor does not see is `not_found`.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Workflows.Application.Support

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> get(d, actor_id, cmd) end)

  defp get(d, actor_id, cmd) do
    actor = Context.resolve!(d, actor_id)

    {workflow, versions} =
      case {cmd[:id], cmd[:area]} do
        {id, nil} when is_binary(id) -> Support.visible!(d, actor, id, d.scope)
        {nil, area} when is_binary(area) -> Support.of_area!(d, actor, area)
        _ -> Context.fail!(:invalid_input, "get takes id or area, one of them")
      end

    Support.view(d, actor, workflow, versions)
  end
end
