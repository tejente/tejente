defmodule Tejente.Knowledge.Shared.Infrastructure.S3Vault.Scratch do
  @moduledoc """
  The local temporary files of parts on their way to S3 (AD9): sealed like every other file, removed by
  whoever made them and, when that process dies first, by this one. What a node that died left behind is
  removed a day later, when one starts.
  """
  use GenServer

  @day 86_400

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc "A path for a new file in `dir`, which only this user can read, removed if the caller dies."
  @spec reserve(Path.t()) :: Path.t()
  def reserve(dir) do
    File.mkdir_p!(dir)
    File.chmod!(dir, 0o700)
    path = Path.join(dir, Base.encode16(:crypto.strong_rand_bytes(16), case: :lower) <> ".part")
    :ok = GenServer.call(__MODULE__, {:watch, path})
    path
  end

  @doc "Removes the file."
  @spec release(Path.t()) :: :ok
  def release(path) do
    _ = File.rm(path)
    GenServer.cast(__MODULE__, {:forget, path})
  end

  @doc "Removes the files of `dir` older than a day."
  @spec sweep(Path.t()) :: :ok
  def sweep(dir) do
    cutoff = System.os_time(:second) - @day

    for name <- ls(dir),
        path = Path.join(dir, name),
        {:ok, %{mtime: mtime}} <- [File.stat(path, time: :posix)],
        mtime < cutoff,
        do: File.rm(path)

    :ok
  end

  defp ls(dir) do
    case File.ls(dir) do
      {:ok, names} -> names
      _ -> []
    end
  end

  @impl true
  def init(opts) do
    :ok = sweep(Keyword.fetch!(opts, :dir))
    {:ok, %{}}
  end

  @impl true
  def handle_call({:watch, path}, {pid, _}, watched),
    do: {:reply, :ok, Map.put(watched, path, Process.monitor(pid))}

  @impl true
  def handle_cast({:forget, path}, watched) do
    {ref, watched} = Map.pop(watched, path)
    _ = ref && Process.demonitor(ref, [:flush])
    {:noreply, watched}
  end

  @impl true
  def handle_info({:DOWN, ref, :process, _, _}, watched) do
    {gone, kept} = Enum.split_with(watched, fn {_, watching} -> watching == ref end)
    Enum.each(gone, fn {path, _} -> File.rm(path) end)
    {:noreply, Map.new(kept)}
  end
end
