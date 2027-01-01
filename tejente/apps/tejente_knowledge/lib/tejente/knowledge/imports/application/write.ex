defmodule Tejente.Knowledge.Imports.Application.Write do
  @moduledoc """
  Writes into the network taken by the import the rows of a checked package, in their order, and then its
  contents, sealed with the key of the new network (NI5, NI6). No content is written inside a transaction. It
  emits no event and tells nobody.
  """
  alias Tejente.Knowledge.Imports.Application.Batches
  alias Tejente.Knowledge.Imports.Domain.Fence
  alias Tejente.Knowledge.Shared.Application.Deps
  alias Tejente.Shared.NetworkPackage.Reader

  @doc """
  `opts`: `agents`, the ids of the members who are agents; `dir`, a folder of its own for a content while it is
  sealed; and `step`, called after each collection and each content (`fn name -> :ok end`).
  """
  @spec run(Deps.t(), term(), Fence.t(), keyword()) ::
          :ok | :lost | :deleted | {:error, String.t()}
  def run(%Deps{} = d, package, %Fence{} = fence, opts) do
    with :ok <- rows(d, package, fence, opts), do: files(d, package, fence, opts)
  end

  defp rows(d, package, fence, opts) do
    agents = Keyword.get(opts, :agents, MapSet.new())

    each(d.import_data.collections(), fn collection ->
      insert = &d.import_data.insert(d.scope, fence, collection, &1, agents)

      case Batches.reduce(package, collection, :ok, &batch(&1, &2, insert)) do
        {:ok, :ok} -> step(opts, collection)
        {:error, gone} when gone in [:lost, :deleted] -> gone
        {:error, reason} -> {:error, "#{collection}: #{to_string_reason(reason)}"}
      end
    end)
  end

  defp files(d, package, fence, opts) do
    store = fn lines -> each(lines, &file(d, package, fence, &1, opts)) end

    case Batches.reduce(package, "knowledge.files", :ok, &batch(&1, &2, store)) do
      {:ok, :ok} -> :ok
      {:error, gone} when gone in [:lost, :deleted] -> gone
      {:error, reason} -> {:error, to_string_reason(reason)}
    end
  end

  # one batch of lines as a step of the reduction
  defp batch(lines, :ok, write) do
    case write.(lines) do
      :ok -> {:ok, :ok}
      gone when gone in [:lost, :deleted] -> {:error, gone}
      {:error, reason} -> {:error, reason}
    end
  end

  defp to_string_reason(reason) when is_binary(reason), do: reason
  # a term may hold what the package says, which its reader is not to see
  defp to_string_reason(reason) when is_atom(reason), do: Atom.to_string(reason)
  defp to_string_reason(_), do: "refused"

  # stored under its own hash, which the vault computes again
  defp file(d, package, fence, %{"sha256" => sha} = line, opts) do
    path = Path.join(Keyword.fetch!(opts, :dir), "content")

    try do
      with {:ok, _} <- spool(package, sha, path),
           :ok <- d.import_data.held(d.scope, fence),
           {:ok, _} <-
             d.vault.put_stream(
               d.scope,
               File.stream!(path, 1_048_576),
               meta(line),
               "sha256:" <> sha
             ) do
        step(opts, "knowledge.files")
      else
        gone when gone in [:lost, :deleted] -> gone
        {:error, reason} -> {:error, "a content could not be stored: #{to_string_reason(reason)}"}
      end
    after
      File.rm(path)
    end
  end

  defp spool(package, sha, path) do
    File.open!(path, [:write, :binary, :raw], fn io ->
      Reader.reduce_file(package, sha, :ok, fn chunk, :ok ->
        :ok = :file.write(io, chunk)
      end)
    end)
  end

  defp meta(line) do
    %{
      name: line["name"],
      media_type: line["media_type"],
      area: line["area"],
      visibility: line["visibility"],
      retain_until: retain_until(line["retain_until"])
    }
  end

  defp retain_until(nil), do: nil

  defp retain_until(iso) do
    {:ok, at, _} = DateTime.from_iso8601(iso)
    at
  end

  defp step(opts, name), do: Keyword.get(opts, :step, fn _ -> :ok end).(name)

  defp each(items, fun) do
    Enum.reduce_while(items, :ok, fn item, :ok ->
      case fun.(item) do
        :ok -> {:cont, :ok}
        other -> {:halt, other}
      end
    end)
  end
end
