defmodule Tejente.Knowledge.Exports.Application.Lease do
  @moduledoc false
  # Keeps the lease of an export while it is prepared (EX8), from a process of its own, so that a long step
  # does not let it end, and says how far it goes. The process ends with its owner.
  alias Tejente.Knowledge.Exports.Application.Workspace

  @seconds 60
  @every 15_000

  def seconds, do: @seconds

  @doc "`renew` is `fn progress -> boolean`."
  def start(renew, dir, every \\ @every) do
    spawn_link(fn ->
      loop(renew, dir, every, %{"step" => "starting", "done" => 0, "total" => 0})
    end)
  end

  @doc "Says the progress; a new step is kept at once."
  def progress(lease, step, done \\ 0, total \\ 0),
    do: send(lease, {:progress, %{"step" => step, "done" => done, "total" => total}})

  def stop(lease) do
    ref = Process.monitor(lease)
    send(lease, :stop)

    receive do
      {:DOWN, ^ref, _, _, _} -> :ok
    end
  end

  defp loop(renew, dir, every, progress) do
    receive do
      :stop ->
        :ok

      {:progress, %{"step" => step} = new} ->
        if step != progress["step"], do: keep(renew, dir, new)
        loop(renew, dir, every, new)
    after
      every ->
        keep(renew, dir, progress)
        loop(renew, dir, every, progress)
    end
  end

  # a database that does not answer now is asked again; a lease that ended is found out at the end
  defp keep(renew, dir, progress) do
    Workspace.touch(dir)
    renew.(progress)
  rescue
    _ -> false
  end
end
