defmodule TejenteWeb.Test.Memory do
  @moduledoc """
  What some processes hold while something runs, above what they held before: the heaps of every process
  under the supervisors given and the binaries they reference, each counted once. The processes are
  collected before each look, so what is counted is what is alive: a file held whole is, and garbage is not.
  The memory of the whole VM would also count the client of the test, which makes the bytes it sends, and
  whatever else runs.
  """
  import ExUnit.Assertions

  @doc "`{result of fun, peak above the baseline in bytes}`."
  def peak(supervisors, fun) do
    base = held(supervisors)
    parent = self()

    sampler =
      spawn_link(fn ->
        loop = fn loop, top ->
          receive do
            :stop -> send(parent, {:peak, top})
          after
            1 -> loop.(loop, max(top, held(supervisors)))
          end
        end

        loop.(loop, base)
      end)

    result = fun.()
    send(sampler, :stop)
    assert_receive {:peak, top}, 5_000
    {result, top - base}
  end

  defp held(supervisors) do
    infos =
      for supervisor <- supervisors,
          pid <- serving(supervisor),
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
