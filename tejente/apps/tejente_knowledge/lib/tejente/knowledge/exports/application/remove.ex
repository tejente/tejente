defmodule Tejente.Knowledge.Exports.Application.Remove do
  @moduledoc """
  Removes an export on request (EX9): a ready one, a failed one, or one being prepared, which ends it.
  """
  alias Tejente.Knowledge.Exports.Application.{Access, Drop}
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), term(), String.t()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor, id) do
    Context.run(fn ->
      by = Access.admin!(d, actor)
      export = d.exports.get(d.scope, id)

      if is_nil(export) or export.state == :removed,
        do: Context.fail!(:not_found, "There is no such export of this network")

      event = %{export_id: id, action: :removed, by: by, at: Context.now(d)}
      :ok = Drop.run(d, export, event)
      %{id: id}
    end)
  end
end
