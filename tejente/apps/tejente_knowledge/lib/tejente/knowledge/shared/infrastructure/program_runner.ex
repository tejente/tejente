defmodule Tejente.Knowledge.Shared.Infrastructure.ProgramRunner do
  @moduledoc """
  Runs an external program on bytes that a stranger may have sent (ADR-099).

  * The program is an absolute path given by the caller from the configuration. It is started by a shell
    with a fixed script (only to redirect the error output): the arguments are a list, passed by
    position and never written into the script. The only file name it gets is one made here.
  * `env -i` empties its environment. It runs in a new folder (0700) that holds the input (0600); the
    folder is removed whatever happens.
  * The time and the output are limited here; the processor and the memory, on Linux, by `prlimit`
    (with `timeout` as a second clock for the case the server itself dies). Elsewhere those two are not
    enforced.
  * The program leads its own process group, which is killed on any limit, when it ends, and when the
    process that asked dies: a helper process, not the caller, owns the port and the folder.
  * What it writes to the error output is thrown away (`/dev/null`), so a warning never becomes text of a
    document nor reaches the log; a caller that reads only messages from it may ask for it
    (`stderr: :merge`). `env` empties again what the shell added.
  """

  @env "/usr/bin/env"
  @shell "/bin/sh"
  @scripts %{discard: ~s(exec "$@" 2>/dev/null), merge: ~s(exec "$@" 2>&1)}
  @prlimit "/usr/bin/prlimit"
  @timeout "/usr/bin/timeout"
  # seconds `timeout` waits beyond our own clock: only for a server that died
  @backstop 5

  @type limits :: %{
          timeout_ms: pos_integer(),
          cpu_seconds: pos_integer(),
          memory_bytes: pos_integer(),
          output_bytes: pos_integer(),
          wait_ms: non_neg_integer()
        }

  @type result ::
          {:ok, non_neg_integer(), binary()}
          | {:error, :busy | :unavailable | :timeout | :output_too_large | :failed}

  @doc """
  Runs `program` with the arguments `args.(path)`, where `path` is a file holding `input`. Answers the
  exit status and what the program wrote to its output.

  Options: `:slots` (the `ProgramSlots` to take a place from), `:tmp_dir` and `:stderr` (`:discard`, the
  default, or `:merge`).
  """
  @spec run(Path.t(), (Path.t() -> [String.t()]), binary(), limits(), keyword()) :: result()
  def run(program, args, input, limits, opts \\ []) do
    caller = self()
    ref = make_ref()

    {helper, monitor} =
      spawn_monitor(fn ->
        send(caller, {ref, guard(caller, program, args, input, limits, opts)})
      end)

    receive do
      {^ref, result} ->
        Process.demonitor(monitor, [:flush])
        result

      {:DOWN, ^monitor, :process, ^helper, _reason} ->
        {:error, :failed}
    end
  end

  defp guard(caller, program, args, input, limits, opts) do
    watch = Process.monitor(caller)
    slots = Keyword.get(opts, :slots, Tejente.Knowledge.Shared.Infrastructure.ProgramSlots)

    with {:ok, wrappers} <- wrappers(program, limits),
         :ok <-
           Tejente.Knowledge.Shared.Infrastructure.ProgramSlots.acquire(slots, limits.wait_ms),
         true <- Process.alive?(caller) do
      with_folder(Keyword.get_lazy(opts, :tmp_dir, &tmp_dir/0), fn folder ->
        path = Path.join(folder, "input")
        write_private!(path, input)
        script = Map.fetch!(@scripts, Keyword.get(opts, :stderr, :discard))
        execute(wrappers ++ [program | args.(path)], script, folder, limits, watch)
      end)
    else
      :busy -> {:error, :busy}
      false -> {:error, :failed}
      error -> error
    end
  end

  # What goes between `env -i` and the program.
  defp wrappers(program, limits) do
    case :os.type() do
      {:unix, :linux} ->
        wrappers = [
          @timeout,
          "--signal=KILL",
          "#{div(limits.timeout_ms, 1000) + @backstop}",
          @prlimit,
          "--cpu=#{limits.cpu_seconds}",
          "--as=#{limits.memory_bytes}",
          "--core=0",
          "--"
        ]

        available([program, @timeout, @prlimit], wrappers)

      _ ->
        available([program], [])
    end
  end

  defp available(programs, wrappers) do
    if Enum.all?(programs, &(Path.type(&1) == :absolute and File.regular?(&1))),
      do: {:ok, wrappers},
      else: {:error, :unavailable}
  end

  defp execute(command, script, folder, limits, watch) do
    # nothing of the server from the first process on, and nothing the shell adds in the program
    environment = [@env, "-i", "LANG=C.UTF-8", "TMPDIR=" <> folder]

    port =
      Port.open({:spawn_executable, @env}, [
        :binary,
        :exit_status,
        args: ["-i", @shell, "-c", script, "sh"] ++ environment ++ command,
        cd: folder
      ])

    group =
      case Port.info(port, :os_pid) do
        {:os_pid, pid} -> pid
        nil -> nil
      end

    deadline = System.monotonic_time(:millisecond) + limits.timeout_ms

    try do
      collect(port, watch, deadline, limits.output_bytes, [], 0)
    after
      # also after a normal end: nothing it started stays behind
      kill_group(group)
      close(port)
    end
  end

  # The port closes by itself when the program dies, at any moment: closing a closed one raises.
  defp close(port) do
    Port.close(port)
  rescue
    ArgumentError -> true
  end

  defp collect(port, watch, deadline, max, output, size) do
    left = max(deadline - System.monotonic_time(:millisecond), 0)

    receive do
      {^port, {:data, data}} ->
        size = size + byte_size(data)

        cond do
          size > max -> {:error, :output_too_large}
          left == 0 -> {:error, :timeout}
          true -> collect(port, watch, deadline, max, [output, data], size)
        end

      {^port, {:exit_status, status}} ->
        {:ok, status, IO.iodata_to_binary(output)}

      {:DOWN, ^watch, :process, _, _} ->
        {:error, :failed}
    after
      left -> {:error, :timeout}
    end
  end

  # The pid is a number the VM gave us; `kill` is the shell's own, since not every image ships the
  # program. A group that is already gone is not an error.
  defp kill_group(nil), do: :ok

  defp kill_group(pid) when is_integer(pid) and pid > 1 do
    System.cmd(@shell, ["-c", "kill -9 -\"$1\"", "sh", Integer.to_string(pid)],
      stderr_to_stdout: true
    )

    :ok
  end

  @doc "The folder of the temporary files (`config`, `:tmp_dir`)."
  @spec tmp_dir() :: Path.t()
  def tmp_dir do
    :tejente_knowledge
    |> Application.get_env(__MODULE__, [])
    |> Keyword.get_lazy(:tmp_dir, fn -> Path.join(System.tmp_dir!(), "tejente-programs") end)
  end

  defp with_folder(base, fun) do
    folder = Path.join(private_base!(base), "run-#{System.pid()}-#{random()}")
    File.mkdir!(folder)

    try do
      File.chmod!(folder, 0o700)
      fun.(folder)
    after
      File.rm_rf(folder)
    end
  end

  # `chmod` fails on a folder of another user, and a link is refused: nobody else chooses where we write.
  defp private_base!(base) do
    File.mkdir_p!(base)
    %File.Stat{type: :directory} = File.lstat!(base)
    File.chmod!(base, 0o700)
    base
  end

  defp write_private!(path, content) do
    File.open!(path, [:write, :exclusive, :binary], fn file ->
      File.chmod!(path, 0o600)
      :ok = IO.binwrite(file, content)
    end)
  end

  defp random, do: Base.url_encode64(:crypto.strong_rand_bytes(9), padding: false)

  @doc """
  Removes the folders that a stopped server left in `base`: only real folders with our name, of a process
  that no longer runs, and with `own: true` (the default, for before anything is run) those of this one.
  Links are never followed.
  """
  @spec sweep(Path.t(), keyword()) :: :ok
  def sweep(base \\ tmp_dir(), opts \\ []) do
    own = Keyword.get(opts, :own, true)

    with {:ok, %File.Stat{type: :directory}} <- File.lstat(base),
         {:ok, names} <- File.ls(base) do
      names
      |> Enum.filter(&left_behind?(base, &1, own))
      |> Enum.each(&File.rm_rf(Path.join(base, &1)))
    end

    :ok
  end

  # A real folder with our name whose process is gone; those of this one only when asked.
  defp left_behind?(base, name, own) do
    with [_, pid] <- Regex.run(~r/\Arun-(\d+)-[A-Za-z0-9_-]+\z/, name),
         {:ok, %File.Stat{type: :directory}} <- File.lstat(Path.join(base, name)) do
      if pid == System.pid(), do: own, else: not alive?(pid)
    else
      _ -> false
    end
  end

  defp alive?(pid) do
    {_, status} =
      System.cmd("/bin/sh", ["-c", "kill -0 \"$1\"", "sh", pid], stderr_to_stdout: true)

    status == 0
  end
end
