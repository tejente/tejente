defmodule Tejente.Knowledge.Exports.Application.Sweep do
  @moduledoc """
  The background process that removes what is over (EX9): the exports past their seven days, the ones
  replaced or removed, and what a server that lost one left in the vault. Safe to repeat.
  """
  alias Tejente.Knowledge.Exports.Application.Drop
  alias Tejente.Knowledge.Exports.Domain.Export
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}

  @spec run(Deps.t()) :: :ok
  def run(%Deps{} = d) do
    now = Context.now(d)

    for export <- d.exports.list(d.scope),
        export.state == :removed or Export.expired?(export, now) do
      Drop.run(d, export, event(export, now))
    end

    :ok
  end

  # only what somebody could still download is worth telling
  defp event(%Export{state: :ready, id: id}, now),
    do: %{export_id: id, action: :removed, by: "system", at: now}

  defp event(_export, _now), do: nil
end
