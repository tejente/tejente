defmodule Tejente.Knowledge.Imports.Application.Check do
  @moduledoc """
  The check of the part of `knowledge` of a package, whole and before anything is written (NI3): every row
  against the columns, types and documents of its collection, every reference, and every content a row names.
  """
  alias Tejente.Knowledge.Exports.Domain.VaultRefs
  alias Tejente.Knowledge.Imports.Application.Batches
  alias Tejente.Knowledge.Imports.Domain.References
  alias Tejente.Knowledge.Shared.Application.Deps

  @files "knowledge.files"
  # the reasons a content is not in a package (NP14)
  @missing ~w(retired not_kept)

  @doc "`actors` are the ids of the members and of the reserved actors of the package."
  @spec run(Deps.t(), term(), MapSet.t()) :: :ok | {:error, String.t()}
  def run(%Deps{} = d, package, actors) do
    network = package.manifest.network.id

    with {:ok, files} <- files(package),
         {:ok, state} <- rows(d, package, network, files),
         :ok <- References.check(state.references, actors),
         :ok <- contents(package, files, state) do
      :ok
    else
      {:error, reason} -> {:error, text(reason)}
    end
  end

  defp text(reason) when is_binary(reason), do: reason
  defp text(reason), do: "the package cannot be read: #{inspect(reason)}"

  # the description of each content the package holds
  defp files(package) do
    with {:ok, files} <-
           Batches.reduce(package, @files, %{}, fn lines, files ->
             Enum.reduce_while(lines, {:ok, files}, &file/2)
           end) do
      held =
        for "files/" <> sha <- Map.keys(package.manifest.entries), into: MapSet.new(), do: sha

      if MapSet.equal?(held, MapSet.new(Map.keys(files))),
        do: {:ok, files},
        else: {:error, "the contents of the package are not those #{@files} describes"}
    end
  end

  defp file(
         %{
           "sha256" => sha,
           "name" => name,
           "media_type" => type,
           "area" => area,
           "visibility" => visibility
         } = line,
         {:ok, files}
       )
       when is_binary(sha) and is_binary(name) and is_binary(type) and is_binary(area) and
              is_binary(visibility) do
    if Map.has_key?(files, sha) or not until?(line["retain_until"]),
      do: {:halt, {:error, "a line of #{@files} is not right"}},
      else: {:cont, {:ok, Map.put(files, sha, line)}}
  end

  defp file(_line, _acc), do: {:halt, {:error, "a line of #{@files} is not right"}}

  defp until?(nil), do: true
  defp until?(iso) when is_binary(iso), do: match?({:ok, _, _}, DateTime.from_iso8601(iso))
  defp until?(_), do: false

  defp rows(d, package, network, files) do
    start = %{
      references: References.new(),
      named: MapSet.new(),
      active: MapSet.new(),
      files: files
    }

    Enum.reduce_while(d.import_data.collections(), {:ok, start}, fn collection, {:ok, state} ->
      case Batches.reduce(package, collection, state, &batch(d, network, collection, &1, &2)) do
        {:ok, state} -> {:cont, {:ok, state}}
        error -> {:halt, error}
      end
    end)
  end

  defp batch(d, network, collection, lines, state) do
    with :ok <- d.import_data.check(network, collection, lines) do
      Enum.reduce_while(lines, {:ok, state}, &note(collection, &1, &2))
    end
  end

  defp note(collection, line, {:ok, state}) do
    case References.add(state.references, collection, line) do
      {:ok, references} ->
        refs = VaultRefs.of(collection, line)

        state = %{
          state
          | references: references,
            named: Enum.reduce(refs, state.named, &MapSet.put(&2, &1)),
            active: active(state.active, collection, line, refs)
        }

        {:cont, {:ok, state}}

      error ->
        {:halt, error}
    end
  end

  # what an active document has is not a content that may be gone
  defp active(active, "knowledge.documents", %{"status" => "active"}, refs),
    do: Enum.reduce(refs, active, &MapSet.put(&2, &1))

  defp active(active, _collection, _line, _refs), do: active

  defp contents(package, files, state) do
    held = MapSet.new(Map.keys(files), &("vault_" <> &1))

    gone =
      for %{reason: reason, sha256: sha} <- package.manifest.missing,
          reason in @missing,
          into: MapSet.new(),
          do: "vault_" <> sha

    cond do
      Enum.any?(package.manifest.missing, &(&1.reason not in @missing)) ->
        {:error, "the package says a content is missing for a reason Tejente does not give"}

      ref = Enum.find(state.named, &(not (MapSet.member?(held, &1) or MapSet.member?(gone, &1)))) ->
        {:error, "a row names the content #{ref}, which the package has not"}

      ref = Enum.find(state.active, &(not MapSet.member?(held, &1))) ->
        {:error, "an active document has the content #{ref}, which the package has not"}

      true ->
        :ok
    end
  end
end
