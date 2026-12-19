defmodule Tejente.Knowledge.AccessRequests.Application.Get do
  @moduledoc "AR2, AR7: one request with its grant and its history, for who asked and who decides in its area."
  alias Tejente.Knowledge.AccessRequests.Application.Support
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do:
      Context.run(fn ->
        actor = Context.resolve!(d, actor_id)
        request = Support.mine!(d, actor, cmd[:id], d.scope)
        Support.view(d, request, history: true)
      end)
end
