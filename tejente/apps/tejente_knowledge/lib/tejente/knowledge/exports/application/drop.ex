defmodule Tejente.Knowledge.Exports.Application.Drop do
  @moduledoc false
  # Removes an export that is marked or to be marked `:removed`: every content it ever asked the vault to keep,
  # and then its row. While a server still holds its lease the row stays, so that what that server writes late
  # is removed by a later sweep.
  alias Tejente.Knowledge.Exports.Domain.Export
  alias Tejente.Knowledge.Shared.Application.Deps

  @spec run(Deps.t(), Export.t(), map() | nil) :: :ok
  def run(%Deps{} = d, %Export{id: id}, event \\ nil) do
    _ = d.exports.remove(d.scope, id, event)

    # read again: a server may have added a content since it was read
    case d.exports.get(d.scope, id) do
      nil ->
        :ok

      export ->
        Enum.each(export.refs, &(:ok = d.vault.shred(d.scope, &1)))
        _ = d.exports.delete(d.scope, id)
        :ok
    end
  end
end
