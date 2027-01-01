defmodule Tejente.Knowledge.Exports.Application.Download do
  @moduledoc """
  Opens a ready export to be downloaded (EX2, EX10): `%{name, size, stream, granted}`. Who asks is looked at
  each time, and the content is opened a block at a time as it is taken, from whichever server is asked.
  `granted` tells the download to the admin log: the delivery edge calls it once it is going to send the file,
  not when it refuses for want of a turn or answers only headers.
  """
  alias Tejente.Knowledge.Exports.Application.{Access, Sealed}
  alias Tejente.Knowledge.Exports.Domain.Export
  alias Tejente.Knowledge.Shared.Application.{Context, Deps, VaultRead}
  alias Tejente.Knowledge.Shared.Domain.{DomainError, VaultReadError}

  @spec run(Deps.t(), term(), String.t()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor, id), do: Context.run(fn -> download(d, actor, id) end)

  defp download(d, actor, id) do
    by = Access.admin!(d, actor)
    now = Context.now(d)
    export = d.exports.get(d.scope, id)

    if is_nil(export) or not Export.downloadable?(export, now),
      do: Context.fail!(:not_found, "There is no export of this network to download")

    stored = kept!(d, export.ref)
    event = %{export_id: id, action: :downloaded, by: by, at: now}

    day = Date.to_iso8601(DateTime.to_date(export.ready_at))
    extension = if export.protection, do: "tejente", else: "zip"

    %{
      name: "#{d.scope.network_id}-export-#{day}.#{extension}",
      size: export.size,
      stream: Sealed.unsalted(stored.stream),
      granted: fn -> :ok = d.exports.record(d.scope, event) end
    }
  end

  defp kept!(d, ref) do
    case d.vault.open(d.scope, ref) do
      nil ->
        VaultRead.missing(d.vault, d.scope, ref)
        unreadable!()

      stored ->
        stored
    end
  rescue
    error in VaultReadError ->
      VaultRead.failed(d.scope, error)
      unreadable!()
  end

  defp unreadable!,
    do:
      Context.fail!(
        :content_unavailable,
        "The export cannot be read now: try again in a moment"
      )
end
