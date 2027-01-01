defmodule Tejente.Knowledge.Exports.Application.Workspace do
  @moduledoc """
  The folder a package is written in before it is sealed (EX12): it holds the content of a network in the
  clear, so it is of one user of the machine, closed to everybody else, and removed whatever ends the work,
  also a process that is killed. What a server that died left behind is removed once nothing has touched it
  for a while (`sweep/0`).

  `config :tejente_knowledge, :export_dir, path`; by default a folder of the temporary directory.
  """
  @stale_seconds 900

  def base,
    do:
      Application.get_env(:tejente_knowledge, :export_dir) ||
        Path.join(System.tmp_dir!(), "tejente-exports")

  @doc """
  Runs `fun` with a new folder of its own, removed afterwards. Raises `File.Error` when none can be made.
  """
  @spec with_dir((Path.t() -> result)) :: result when result: term()
  def with_dir(fun) do
    dir = Path.join(private_base!(), Base.encode16(:crypto.strong_rand_bytes(16), case: :lower))
    watcher = watch(self(), dir)

    try do
      File.mkdir!(dir)
      File.chmod!(dir, 0o700)
      fun.(dir)
    after
      File.rm_rf(dir)
      send(watcher, :done)
    end
  end

  @doc "Says that the work in `dir` goes on, so that no sweep takes it for abandoned."
  @spec touch(Path.t()) :: :ok
  def touch(dir) do
    _ = File.touch(dir)
    :ok
  end

  @doc "Removes the folders nothing has touched for `stale` seconds."
  @spec sweep(non_neg_integer()) :: :ok
  def sweep(stale \\ @stale_seconds) do
    base = base()
    cutoff = System.os_time(:second) - stale

    with {:ok, %{type: :directory}} <- File.lstat(base),
         {:ok, names} <- File.ls(base) do
      for name <- names,
          dir = Path.join(base, name),
          last_write(dir) <= cutoff,
          do: File.rm_rf(dir)
    end

    :ok
  end

  # A folder that is a link, or of another user (chmod is refused then), is not used.
  defp private_base! do
    base = base()
    File.mkdir_p!(base)

    case File.lstat!(base) do
      %{type: :directory} -> File.chmod!(base, 0o700)
      _ -> raise File.Error, reason: :enotdir, action: "use the export folder", path: base
    end

    base
  end

  defp watch(owner, dir) do
    spawn(fn ->
      ref = Process.monitor(owner)

      receive do
        :done -> :ok
        {:DOWN, ^ref, _, _, _} -> File.rm_rf(dir)
      end
    end)
  end

  defp last_write(dir) do
    [dir | Path.wildcard(Path.join(dir, "*"), match_dot: true)]
    |> Enum.flat_map(fn path ->
      case File.stat(path, time: :posix) do
        {:ok, %{mtime: mtime}} -> [mtime]
        _ -> []
      end
    end)
    |> Enum.max(fn -> 0 end)
  end
end
