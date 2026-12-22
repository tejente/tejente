defmodule Tejente.Knowledge.Shared.Infrastructure.S3Vault.Scratch do
  @moduledoc """
  The local temporary files of parts on their way to S3 (AD9): sealed like every other file, removed by
  whoever made them and, when that process dies first, by this one. What a node that died left behind is
  removed once it is a day old, when one starts and every hour after; never a file in use here.

  The folder is of one user of the machine: its name has the uid, and it is used only when it is a folder
  (not a link) owned by that user, closed to everybody else.
  """
  use GenServer

  @day 86_400
  @every 3_600_000

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc "The folder used when none is configured."
  @spec default_dir() :: Path.t()
  def default_dir, do: Path.join(System.tmp_dir!(), "tejente-parts-#{uid()}")

  @doc "A path for a new file in `dir`, which only this user can read, removed if the caller dies."
  @spec reserve(Path.t()) :: Path.t()
  def reserve(dir) do
    File.mkdir_p!(dir)

    if not ours?(dir),
      do: raise("the temporary folder #{dir} is a link or belongs to another user")

    File.chmod!(dir, 0o700)
    path = Path.join(dir, random() <> ".part")
    :ok = GenServer.call(__MODULE__, {:watch, path})
    path
  end

  @doc "Removes the file."
  @spec release(Path.t()) :: :ok
  def release(path) do
    _ = File.rm(path)
    GenServer.cast(__MODULE__, {:forget, path})
  end

  @doc "Removes the files of `dir` older than a day, but those in `keep`."
  @spec sweep(Path.t(), %{optional(Path.t()) => term()}) :: :ok
  def sweep(dir, keep \\ %{}) do
    cutoff = System.os_time(:second) - @day

    if ours?(dir) do
      for name <- ls(dir),
          path = Path.join(dir, name),
          not is_map_key(keep, path),
          {:ok, %{mtime: mtime}} <- [File.stat(path, time: :posix)],
          mtime < cutoff,
          do: File.rm(path)
    end

    :ok
  end

  defp ours?(dir) do
    case File.lstat(dir) do
      {:ok, %{type: :directory, uid: owner}} -> owner == uid()
      _ -> false
    end
  end

  # there is no call for it: a file made now is of this user
  defp uid do
    probe = Path.join(System.tmp_dir!(), "tejente-uid-" <> random())
    File.write!(probe, "", [:exclusive])

    try do
      File.lstat!(probe).uid
    after
      File.rm(probe)
    end
  end

  defp random, do: Base.encode16(:crypto.strong_rand_bytes(16), case: :lower)

  defp ls(dir) do
    case File.ls(dir) do
      {:ok, names} -> names
      _ -> []
    end
  end

  @impl true
  def init(opts) do
    dir = Keyword.fetch!(opts, :dir)
    :ok = sweep(dir)
    Process.send_after(self(), :tick, @every)
    {:ok, %{watched: %{}, dirs: MapSet.new([dir])}}
  end

  @impl true
  def handle_call({:watch, path}, {pid, _}, state) do
    state = %{state | dirs: MapSet.put(state.dirs, Path.dirname(path))}
    {:reply, :ok, put_in(state.watched[path], Process.monitor(pid))}
  end

  @impl true
  def handle_cast({:forget, path}, state) do
    {ref, watched} = Map.pop(state.watched, path)
    _ = ref && Process.demonitor(ref, [:flush])
    {:noreply, %{state | watched: watched}}
  end

  @impl true
  def handle_info(:tick, state) do
    Enum.each(state.dirs, &sweep(&1, state.watched))
    Process.send_after(self(), :tick, @every)
    {:noreply, state}
  end

  def handle_info({:sweep, dir}, state) do
    :ok = sweep(dir, state.watched)
    {:noreply, state}
  end

  def handle_info({:DOWN, ref, :process, _, _}, state) do
    {gone, kept} = Enum.split_with(state.watched, fn {_, watching} -> watching == ref end)
    Enum.each(gone, fn {path, _} -> File.rm(path) end)
    {:noreply, %{state | watched: Map.new(kept)}}
  end
end
