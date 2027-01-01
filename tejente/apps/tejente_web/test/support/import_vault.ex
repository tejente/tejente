defmodule TejenteWeb.Test.ImportVault do
  @moduledoc """
  The disk vault with a hook before and after some calls, so that a test can act at that moment:
  `put_env(:tejente_web, __MODULE__, fn event -> ... end)`, with `{:purge, scope}`, `{:purged, scope}`,
  `{:stage_close, scope}` and `{:stage_drop, scope}`.
  """
  alias Tejente.Knowledge.Shared.Infrastructure.DiskVault

  defp hook(event),
    do: Application.get_env(:tejente_web, __MODULE__, fn _ -> :ok end).(event)

  def purge(scope) do
    hook({:purge, scope})
    :ok = DiskVault.purge(scope)
    hook({:purged, scope})
    :ok
  end

  def stage_close(handle) do
    result = DiskVault.stage_close(handle)
    hook({:stage_close, nil})
    result
  end

  def stage_drop(scope, upload) do
    hook({:stage_drop, scope})
    DiskVault.stage_drop(scope, upload)
  end

  defdelegate put(scope, content, meta), to: DiskVault
  defdelegate get(scope, ref), to: DiskVault
  defdelegate put_stream(scope, source, meta, fingerprint), to: DiskVault
  defdelegate open(scope, ref), to: DiskVault
  defdelegate exists?(scope, ref), to: DiskVault
  defdelegate stage_open(scope, upload, number), to: DiskVault
  defdelegate stage_write(handle, bytes), to: DiskVault
  defdelegate stage_abort(handle), to: DiskVault
  defdelegate stage_parts(scope, upload), to: DiskVault
  defdelegate stage_stream(scope, upload, number), to: DiskVault
  defdelegate stage_sweep(scope, older_than), to: DiskVault
  defdelegate stage_bind(scope, upload, document), to: DiskVault
  defdelegate stage_drop_document(scope, document), to: DiskVault
  defdelegate shred(scope, ref), to: DiskVault
  defdelegate list_expired(scope, now), to: DiskVault
end
