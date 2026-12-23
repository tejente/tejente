defmodule Tejente.Knowledge.Shared.Application.ProbeVault do
  @moduledoc """
  ON5, ON7: writes a file in the vault, reads it back and removes it, in a reserved scope that cannot be the
  id of a network (ids have no `_`). The scope is purged whatever happens, so nothing is left behind, also
  when the run fails half way. One run at a time in the installation (one application server, INS1); it
  runs outside any transaction, since the vault may be a remote service.

  `report`, optional, is told what failed (ON6): the outcome and a text with the path and the reason of a file
  error, or only the kind of any other, since a remote store may answer with more than should be written.
  """
  alias Tejente.Knowledge.Shared.Domain.Scope

  @scope "_system_check"

  @type answer :: :ok | {:error, :write_failed | :read_failed | :mismatch | :remove_failed}

  @spec run(%{required(:vault) => module(), optional(:report) => (atom(), String.t() -> any())}) ::
          answer()
  def run(%{vault: vault} = input) do
    report = Map.get(input, :report, fn _outcome, _detail -> :ok end)

    :global.trans(
      {__MODULE__, self()},
      fn -> vault |> probe(Scope.new(@scope)) |> told(report) end,
      [node()]
    )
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
      {:error, reason} -> {:error, :write_failed, reason}
    end
  rescue
    exception -> {:error, :write_failed, exception}
  catch
    _, reason -> {:error, :write_failed, reason}
  end

  defp read(vault, scope, ref, content) do
    case vault.get(scope, ref) do
      %{content: ^content} -> :ok
      %{content: _} -> {:error, :mismatch, :other_content}
      nil -> {:error, :read_failed, :not_found}
    end
  rescue
    exception -> {:error, :read_failed, exception}
  catch
    _, reason -> {:error, :read_failed, reason}
  end

  # a vault that only marks for removal (S3) removes now what it marked
  defp remove(vault, scope) do
    :ok = vault.purge(scope)
    if function_exported?(vault, :flush, 1), do: :ok = vault.flush(scope)
    :ok
  rescue
    exception -> {:error, :remove_failed, exception}
  catch
    _, reason -> {:error, :remove_failed, reason}
  end

  defp told(:ok, _report), do: :ok

  defp told({:error, outcome, reason}, report) do
    report.(outcome, detail(reason))
    {:error, outcome}
  end

  defp detail(%File.Error{} = error), do: Exception.message(error)
  defp detail(%kind{}), do: inspect(kind)
  defp detail(reason) when is_atom(reason), do: inspect(reason)
  defp detail(_reason), do: "unexpected answer"
end
