defmodule TejenteWeb.MemoryMeasureTest do
  # The measure of the memory tests of custody (CU21) counts what it says.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.Memory, only: [peak: 2]

  # a server process that starts a task, which holds `size` bytes for a while
  defp serve(size) do
    receive do
      {:go, from} ->
        {:ok, _} =
          Task.start(fn ->
            bytes = :binary.copy(<<1>>, size)
            Process.sleep(100)
            send(from, {:held, byte_size(bytes)})
          end)

        serve(size)
    end
  end

  test "CU21 what a task started by a request holds is counted" do
    worker = %{id: :worker, start: {Task, :start_link, [fn -> serve(20_000_000) end]}}
    {:ok, supervisor} = Supervisor.start_link([worker], strategy: :one_for_one)
    [{_, server, _, _}] = Supervisor.which_children(supervisor)

    {_, held} =
      peak([supervisor], fn ->
        send(server, {:go, self()})
        assert_receive {:held, 20_000_000}, 5_000
      end)

    assert held >= 20_000_000
  end
end
