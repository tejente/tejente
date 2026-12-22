defmodule Tejente.Knowledge.Shared.Infrastructure.DiskVault.Files do
  @moduledoc """
  What there is in the directory of a disk vault, by the names `DiskVault` writes (AD10, AD13). It only looks,
  and never follows a symbolic link below the directory itself.
  """

  @stage ".stage"

  @typedoc "Nothing, a regular file, or anything else under that name (a link, a folder, unreadable)."
  @type state :: nil | :file | :other

  @typedoc """
  A ref: its record, its content, the temporary files of writes and what a removal set aside and did not delete.
  """
  @type entry :: %{
          json: state(),
          bin: state(),
          temps: [Path.t()],
          aside: %{json: [Path.t()], bin: [Path.t()]}
        }

  @doc "The names in the vault directory."
  @spec root(Path.t()) :: {:ok, [String.t()]} | {:error, atom()}
  def root(dir) do
    with {:ok, names} <- File.ls(dir), do: {:ok, Enum.sort(names)}
  end

  @doc "Whether `path` is a folder itself, not a link to one."
  @spec folder?(Path.t()) :: boolean()
  def folder?(path), do: match?({:ok, %{type: :directory}}, File.lstat(path))

  @doc "The files of the folder of a network, by ref, and how many uploads have parts in it."
  @spec network(Path.t()) ::
          {:ok, %{refs: %{String.t() => entry()}, unfinished: non_neg_integer()}}
          | {:error, atom()}
  def network(path) do
    with {:ok, %{type: :directory}} <- File.lstat(path),
         {:ok, names} <- File.ls(path) do
      {:ok, %{refs: Enum.reduce(names, %{}, &add(&2, path, &1)), unfinished: unfinished(path)}}
    else
      {:ok, %{type: :symlink}} -> {:error, :link}
      {:ok, _} -> {:error, :enotdir}
      {:error, reason} -> {:error, reason}
    end
  end

  defp add(refs, path, name) do
    cond do
      match = Regex.run(~r/\A(vault_[0-9a-f]{64})\.(json|bin)\z/, name) ->
        [_, ref, kind] = match
        kind = if kind == "json", do: :json, else: :bin
        put(refs, ref, &Map.put(&1, kind, state(Path.join(path, name))))

      match = Regex.run(~r/\A\.(vault_[0-9a-f]{64})\.(json|bin)\.aside-[0-9a-f]{12}\z/, name) ->
        [_, ref, kind] = match
        kind = if kind == "json", do: :json, else: :bin
        aside = Path.join(path, name)

        if state(aside) == :file,
          do:
            put(refs, ref, &update_in(&1.aside[kind], fn paths -> Enum.sort([aside | paths]) end)),
          else: refs

      ref = temporary(name) ->
        temp = Path.join(path, name)

        if state(temp) == :file,
          do: put(refs, ref, &Map.update!(&1, :temps, fn temps -> [temp | temps] end)),
          else: refs

      true ->
        refs
    end
  end

  @doc """
  The name a removal gives a record or a content before it deletes it: its own, so that it is never taken for a
  temporary file of a write.
  """
  @spec aside_name(String.t()) :: String.t()
  def aside_name(name),
    do: ".#{name}.aside-#{Base.encode16(:crypto.strong_rand_bytes(6), case: :lower)}"

  # what a write that died half way leaves: of `put_stream`, and of the writing of a file or a record
  defp temporary(name) do
    pattern =
      ~r/\A\.(vault_[0-9a-f]{64})\.(?:(?:json|bin)\.[0-9A-Fa-f]{12}|[0-9A-Fa-f]{12}\.tmp)\z/

    case Regex.run(pattern, name) do
      [_, ref] -> ref
      nil -> nil
    end
  end

  defp put(refs, ref, fun),
    do: Map.put(refs, ref, fun.(Map.get(refs, ref, empty())))

  defp empty, do: %{json: nil, bin: nil, temps: [], aside: %{json: [], bin: []}}

  @doc "What is under `path`, without following it."
  @spec state(Path.t()) :: state()
  def state(path) do
    case File.lstat(path) do
      {:ok, %{type: :regular}} -> :file
      {:error, :enoent} -> nil
      _ -> :other
    end
  end

  defp unfinished(path) do
    stage = Path.join(path, @stage)

    with true <- folder?(stage),
         {:ok, uploads} <- File.ls(stage) do
      length(uploads)
    else
      _ -> 0
    end
  end
end
