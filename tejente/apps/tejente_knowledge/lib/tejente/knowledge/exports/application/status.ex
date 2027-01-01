defmodule Tejente.Knowledge.Exports.Application.Status do
  @moduledoc """
  The exports of the network as an administrator sees them (EX1), newest first: at most one being prepared,
  with its progress, and one ready, or the last that failed.
  """
  alias Tejente.Knowledge.Exports.Application.Access
  alias Tejente.Knowledge.Exports.Domain.Export
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), term()) :: {:ok, [map()]} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor) do
    Context.run(fn ->
      _ = Access.admin!(d, actor)
      now = Context.now(d)

      for export <- d.exports.list(d.scope),
          export.state != :removed,
          do: Export.view(export, now)
    end)
  end
end
