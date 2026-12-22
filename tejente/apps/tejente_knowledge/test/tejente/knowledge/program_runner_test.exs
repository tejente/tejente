defmodule Tejente.Knowledge.ProgramRunnerTest do
  # ADR-099: what holds around the program that reads a file a stranger sent. The programs here are fake
  # ones that hang, flood, fail or tell what they see.
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Shared.Infrastructure.{ProgramRunner, ProgramSlots}

  # Generous on purpose: a test that means to reach a limit lowers it, the others must not, however slow
  # the machine.
  @limits %{
    timeout_ms: 30_000,
    cpu_seconds: 10,
    memory_bytes: 1_073_741_824,
    output_bytes: 100_000,
    wait_ms: 20_000
  }
  @linux :os.type() == {:unix, :linux}

  setup do
    root = Path.join(System.tmp_dir!(), "runner-test-#{System.unique_integer([:positive])}")
    File.mkdir_p!(root)
    on_exit(fn -> File.rm_rf!(root) end)
    base = Path.join(root, "work")

    slots = :"slots_#{System.unique_integer([:positive])}"
    start_supervised!({ProgramSlots, name: slots, sweep: false, slots: 2})

    %{root: root, base: base, pids: Path.join(root, "pids"), opts: [tmp_dir: base, slots: slots]}
  end

  defp program(root, body) do
    path = Path.join(root, "fake-#{System.unique_integer([:positive])}")
    File.write!(path, "#!/bin/sh\n" <> body)
    File.chmod!(path, 0o700)
    path
  end

  defp run(program, ctx, limits \\ %{}, input \\ "input") do
    ProgramRunner.run(program, &[&1], input, Map.merge(@limits, limits), ctx.opts)
  end

  # A program that starts another one and waits for it for ever, leaving both pids.
  defp hanging(ctx) do
    program(ctx.root, """
    sleep 30 &
    echo "$$ $!" > #{ctx.pids}
    wait
    """)
  end

  defp pids(ctx) do
    eventually(fn ->
      with {:ok, text} <- File.read(ctx.pids),
           [_, _] = pids <- String.split(text),
           do: pids,
           else: (_ -> nil)
    end)
  end

  # by the OS: a zombie would still be listed
  defp gone?(pid), do: match?({"", _}, System.cmd("ps", ["-o", "pid=", "-p", pid]))

  # up to 10 s
  defp eventually(fun, left \\ 1_000) do
    case fun.() do
      falsy when falsy in [nil, false] and left > 0 ->
        Process.sleep(10)
        eventually(fun, left - 1)

      value ->
        value
    end
  end

  defp leftovers(ctx) do
    case File.ls(ctx.base) do
      {:ok, names} -> names
      {:error, :enoent} -> []
    end
  end

  test "answers the status and what the program wrote, and leaves no file", ctx do
    fake = program(ctx.root, ~s(cat "$1"; exit 3\n))
    assert {:ok, 3, "input"} = run(fake, ctx)
    assert leftovers(ctx) == []
  end

  test "what the program writes to the error output is thrown away, unless it is asked for",
       ctx do
    fake = program(ctx.root, ~s(echo "warning: of the document" >&2\necho text\n))
    assert {:ok, 0, "text\n"} = run(fake, ctx)

    merged = %{ctx | opts: [stderr: :merge] ++ ctx.opts}
    assert {:ok, 0, "warning: of the document\ntext\n"} = run(fake, merged)
  end

  test "the folder is 0700 and the file 0600, with a name made by us", ctx do
    fake = program(ctx.root, ~s(ls -ld . "$1"\n))
    assert {:ok, 0, listing} = run(fake, ctx)
    assert [file, folder] = listing |> String.split("\n", trim: true) |> Enum.sort()
    assert file =~ ~r/\A-rw-------.*#{Regex.escape(ctx.base)}\/run-\d+-[\w-]+\/input\z/
    assert folder =~ ~r/\Adrwx------/
    assert {:ok, %{mode: mode}} = File.stat(ctx.base)
    assert Bitwise.band(mode, 0o777) == 0o700
  end

  test "the program gets none of the variables of the server", ctx do
    secrets = ~w(SECRET_KEY_BASE DATABASE_URL TEJENTE_VAULT_KEY OPENROUTER_API_KEY RELEASE_COOKIE)
    name = "TEJENTE_TEST_SECRET_#{System.unique_integer([:positive])}"
    System.put_env(name, "s3cret-value")
    on_exit(fn -> System.delete_env(name) end)
    assert System.get_env(name) == "s3cret-value"

    # `env` as the program prints exactly the environment it was given
    assert {:ok, 0, output} =
             ProgramRunner.run("/usr/bin/env", fn _ -> [] end, "", @limits, ctx.opts)

    assert ["LANG=C.UTF-8", "TMPDIR=" <> _] =
             output |> String.split("\n", trim: true) |> Enum.sort()

    # and through a script, which only adds what the shell itself sets
    assert {:ok, 0, output} = run(program(ctx.root, "env\n"), ctx)
    refute output =~ "s3cret-value"
    for secret <- [name | secrets], do: refute(output =~ secret <> "=")
    refute output =~ "HOME="
    refute output =~ "PATH=/Users"
  end

  test "a program that hangs is killed at its time, with what it started", ctx do
    assert {:error, :timeout} = run(hanging(ctx), ctx, %{timeout_ms: 3_000})
    [program, child] = pids(ctx)
    assert eventually(fn -> gone?(program) and gone?(child) end)
    assert leftovers(ctx) == []
  end

  test "a program that floods the output is killed at the size", ctx do
    fake = program(ctx.root, "echo \"$$ $$\" > #{ctx.pids}\nexec yes\n")
    assert {:error, :output_too_large} = run(fake, ctx, %{output_bytes: 10_000})
    [pid, _] = pids(ctx)
    assert eventually(fn -> gone?(pid) end)
    assert leftovers(ctx) == []
  end

  test "when whoever asked is killed, the program is killed and its file removed", ctx do
    fake = hanging(ctx)
    caller = spawn(fn -> run(fake, ctx, %{timeout_ms: 60_000}) end)
    [program, child] = pids(ctx)
    assert [_folder] = leftovers(ctx)

    Process.exit(caller, :kill)

    assert eventually(fn -> gone?(program) and gone?(child) end)
    assert eventually(fn -> leftovers(ctx) == [] end)
  end

  test "what a program that ends leaves behind is killed too", ctx do
    fake = program(ctx.root, "sleep 30 >/dev/null 2>&1 &\necho \"$$ $!\" > #{ctx.pids}\n")
    assert {:ok, 0, ""} = run(fake, ctx)
    [_, child] = pids(ctx)
    assert eventually(fn -> gone?(child) end)
  end

  test "few at once: who waits too long is told it is busy, and a dead holder frees its place",
       ctx do
    slots = :"one_#{System.unique_integer([:positive])}"
    start_supervised!({ProgramSlots, name: slots, sweep: false, slots: 1}, id: slots)
    ctx = %{ctx | opts: [tmp_dir: ctx.base, slots: slots]}
    fake = hanging(ctx)

    holder = spawn(fn -> run(fake, ctx, %{timeout_ms: 60_000}) end)
    pids(ctx)

    quick = program(ctx.root, "echo ok\n")
    assert {:error, :busy} = run(quick, ctx, %{wait_ms: 100})

    Process.exit(holder, :kill)
    assert {:ok, 0, "ok\n"} = run(quick, ctx)
  end

  test "a program that is not there, or not given whole, is not run", ctx do
    assert {:error, :unavailable} = run(Path.join(ctx.root, "nothing"), ctx)
    assert {:error, :unavailable} = run("yes", ctx)
  end

  # `prlimit` exists on Linux only: elsewhere these two limits are not enforced, and only time and output
  # hold. Each test says which it proved.
  test "the processor time is limited (enforced on Linux only)", ctx do
    fake = program(ctx.root, "exec /usr/bin/perl -e '1 while 1'\n")

    # where the processor is limited the clock must not come first; elsewhere only the clock stops it
    clock = if @linux, do: 30_000, else: 2_000
    result = run(fake, ctx, %{cpu_seconds: 1, timeout_ms: clock})

    if @linux do
      assert {:ok, status, _} = result
      assert status > 128
    else
      IO.puts(
        "\n  [#{inspect(:os.type())}] CPU limit NOT enforced here: only the clock stopped it"
      )

      assert {:error, :timeout} = result
    end
  end

  test "the memory is limited (enforced on Linux only)", ctx do
    fake = program(ctx.root, "exec /usr/bin/perl -e '$x = \"a\" x 600000000; print \"got it\"'\n")
    result = run(fake, ctx, %{memory_bytes: 300_000_000})

    if @linux do
      assert {:ok, status, output} = result
      assert status != 0
      refute output =~ "got it"
    else
      IO.puts("\n  [#{inspect(:os.type())}] memory limit NOT enforced here")
      assert {:ok, 0, "got it"} = result
    end
  end

  test "what a stopped server left is removed, without touching the rest or following links",
       ctx do
    File.mkdir_p!(ctx.base)
    outside = Path.join(ctx.root, "outside")
    File.mkdir_p!(outside)
    File.write!(Path.join(outside, "keep"), "keep")

    port = Port.open({:spawn_executable, "/bin/sleep"}, [:exit_status, args: ["20"]])
    {:os_pid, alive} = Port.info(port, :os_pid)
    on_exit(fn -> System.cmd("kill", ["#{alive}"], stderr_to_stdout: true) end)

    {dead, 0} = System.cmd("/bin/sh", ["-c", "echo $$"])

    stale = Path.join(ctx.base, "run-#{String.trim(dead)}-abc")
    mine = Path.join(ctx.base, "run-#{System.pid()}-abc")
    other = Path.join(ctx.base, "run-#{alive}-abc")
    foreign = Path.join(ctx.base, "something-else")
    link = Path.join(ctx.base, "run-#{String.trim(dead)}-link")

    for folder <- [stale, mine, other, foreign], do: File.mkdir_p!(folder)
    File.write!(Path.join(stale, "input"), "text of a document")
    File.ln_s!(outside, Path.join(stale, "inner-link"))
    File.ln_s!(outside, link)

    ProgramRunner.sweep(ctx.base)

    refute File.exists?(stale)
    refute File.exists?(mine)
    assert File.dir?(other)
    assert File.dir?(foreign)
    assert {:ok, %{type: :symlink}} = File.lstat(link)
    assert File.read!(Path.join(outside, "keep")) == "keep"
  end

  test "the folders of this process are swept once per boot, not when the slots restart", ctx do
    {dead, 0} = System.cmd("/bin/sh", ["-c", "echo $$"])
    stale = Path.join(ctx.base, "run-#{String.trim(dead)}-abc")
    mine = Path.join(ctx.base, "run-#{System.pid()}-abc")
    boot = {__MODULE__, System.unique_integer()}
    on_exit(fn -> :persistent_term.erase(boot) end)

    start = fn id ->
      slots = :"boot_#{System.unique_integer([:positive])}"
      start_supervised!({ProgramSlots, name: slots, tmp_dir: ctx.base, boot: boot}, id: id)
    end

    File.mkdir_p!(mine)
    start.(:first)
    refute File.exists?(mine)
    stop_supervised!(:first)

    # a run of this process is using its folder when the slots come back
    for folder <- [stale, mine], do: File.mkdir_p!(folder)
    start.(:again)
    assert File.dir?(mine)
    refute File.exists?(stale)
  end
end
