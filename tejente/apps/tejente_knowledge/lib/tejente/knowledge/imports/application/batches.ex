defmodule Tejente.Knowledge.Imports.Application.Batches do
  @moduledoc false
  # The lines of a collection a few at a time, so that a package of any size is read in bounded memory.
  alias Tejente.Shared.NetworkPackage.Reader

  @lines 200
  @bytes 4 * 1_048_576

  @doc "Calls `fun` with each batch of `collection`, in order; ends at the first `{:error, reason}`."
  @spec reduce(Reader.t(), String.t(), acc, ([map()], acc -> {:ok, acc} | {:error, term()})) ::
          {:ok, acc} | {:error, term()}
        when acc: term()
  def reduce(package, collection, acc, fun) do
    if Map.has_key?(package.manifest.collections, collection),
      do: read(package, collection, acc, fun),
      else: {:ok, acc}
  end

  defp read(package, collection, acc, fun) do
    take = fn line, {lines, count, bytes, acc} ->
      lines = [line | lines]
      bytes = bytes + :erlang.external_size(line)

      if count + 1 >= @lines or bytes >= @bytes,
        do: {[], 0, 0, flush(lines, acc, fun)},
        else: {lines, count + 1, bytes, acc}
    end

    case Reader.reduce_collection(package, collection, {[], 0, 0, acc}, take) do
      {:ok, {[], _, _, acc}} -> {:ok, acc}
      {:ok, {lines, _, _, acc}} -> {:ok, flush(lines, acc, fun)}
      error -> error
    end
  catch
    :throw, {__MODULE__, reason} -> {:error, reason}
  end

  defp flush(lines, acc, fun) do
    case fun.(Enum.reverse(lines), acc) do
      {:ok, acc} -> acc
      {:error, reason} -> throw({__MODULE__, reason})
    end
  end
end
