defmodule Tejente.Knowledge.Shared.Application.ProbeVault do
  @moduledoc """
  ON5, ON7: writes a file in the vault, reads it back and removes it, in a reserved scope that cannot be the
  id of a network (ids have no `_`). The scope is purged whatever happens, so nothing is left behind, also
  when the run fails half way. One run at a time in the installation (one application server, INS1); it
  runs outside any transaction, since the vault may be a remote service.
  """
  alias Tejente.Knowledge.Shared.Domain.Scope

  @scope "_system_check"

  @type answer :: :ok | {:error, :write_failed | :read_failed | :mismatch | :remove_failed}

  @spec run(%{vault: module()}) :: answer()
  def run(%{vault: vault}) do
    :global.trans({__MODULE__, self()}, fn -> probe(vault, Scope.new(@scope)) end, [node()])
  end

  defp probe(vault, scope) do
    content = "tejente system check " <> Base.encode16(:crypto.strong_rand_bytes(16))

    outcome = write_and_read(vault, scope, content)
    removed = remove(vault, scope)
    if outcome == :ok, do: removed, else: outcome
  end

  defp write_and_read(vault, scope, content) do
    with {:ok, ref} <- write(vault, scope, content), do: read(vault, scope, ref, content)
  end

  defp write(vault, scope, content) do
    meta = %{
      name: "system-check.txt",
      media_type: "text/plain",
      area: "_system",
      visibility: "private",
      retain_until: nil
    }

    case vault.put(scope, content, meta) do
      {:ok, %{ref: ref}} -> {:ok, ref}
      {:error, _} -> {:error, :write_failed}
    end
  rescue
    _ -> {:error, :write_failed}
  catch
    _, _ -> {:error, :write_failed}
  end

  defp read(vault, scope, ref, content) do
    case vault.get(scope, ref) do
      %{content: ^content} -> :ok
      %{content: _} -> {:error, :mismatch}
      nil -> {:error, :read_failed}
    end
  rescue
    _ -> {:error, :read_failed}
  catch
    _, _ -> {:error, :read_failed}
  end

  # a vault that only marks for removal (S3) removes now what it marked
  defp remove(vault, scope) do
    :ok = vault.purge(scope)
    if function_exported?(vault, :flush, 1), do: :ok = vault.flush(scope)
    :ok
  rescue
    _ -> {:error, :remove_failed}
  catch
    _, _ -> {:error, :remove_failed}
  end
end
