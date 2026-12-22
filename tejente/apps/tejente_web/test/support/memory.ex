defmodule TejenteWeb.Test.Memory do
  @moduledoc """
  What some processes hold while something runs, above what they held before: the heaps of every process
  under the supervisors given, and of the processes started while it runs on their behalf (a task of a
  request, such as the one that keeps a claim: `$callers` or `$ancestors` lead to one of them), and the
  binaries they reference, each counted once. A process started with a bare `spawn` is not seen, nor one
  that already ran and is under none of the supervisors. The processes are
  collected before each look, so what is counted is what is alive: a file held whole is, and garbage is not.
  The memory of the whole VM would also count the client of the test, which makes the bytes it sends, and
  whatever else runs.
  """
  import ExUnit.Assertions

  @doc "`{result of fun, peak above the baseline in bytes}`."
  def peak(supervisors, fun) do
    before = MapSet.new(Process.list())
    base = held(supervisors, before)
    parent = self()

    sampler =
      spawn_link(fn ->
        loop = fn loop, top ->
          receive do
            :stop -> send(parent, {:peak, top})
          after
            1 -> loop.(loop, max(top, held(supervisors, before)))
          end
        end

        loop.(loop, base)
      end)

    result = fun.()
    send(sampler, :stop)
    assert_receive {:peak, top}, 5_000
    {result, top - base}
  end

  defp held(supervisors, before) do
    under = Enum.flat_map(supervisors, &serving/1)

    infos =
      for pid <- under ++ started_for(under, before),
          true == :erlang.garbage_collect(pid),
          info = Process.info(pid, [:memory, :binary]),
          do: info

    heaps = Enum.sum(Enum.map(infos, & &1[:memory]))

    binaries =
      infos
      |> Enum.flat_map(& &1[:binary])
      |> Map.new(fn {id, size, _} -> {id, size} end)

    heaps + Enum.sum(Map.values(binaries))
  end

  # the processes started since `before` for one of `under`
  defp started_for(under, before) do
    under = MapSet.new(under)

    for pid <- Process.list(),
        pid != self(),
        not MapSet.member?(before, pid),
        not MapSet.member?(under, pid),
        Enum.any?(behind(pid), &MapSet.member?(under, &1)),
        do: pid
  end

  defp behind(pid) do
    case Process.info(pid, :dictionary) do
      {:dictionary, entries} ->
        for {key, pids} <- entries, key in [:"$callers", :"$ancestors"], pid <- pids, do: pid

      nil ->
        []
    end
  end

  # every process under a supervisor, at any depth
  defp serving(supervisor) do
    for {_, pid, type, _} <- children(supervisor), is_pid(pid), reduce: [] do
      acc ->
        below = if type == :supervisor, do: serving(pid), else: []
        [pid | below] ++ acc
    end
  end

  defp children(supervisor) do
    Supervisor.which_children(supervisor)
  catch
    :exit, _ -> []
  end
end
