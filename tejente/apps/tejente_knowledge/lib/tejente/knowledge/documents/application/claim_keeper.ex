defmodule Tejente.Knowledge.Documents.Application.ClaimKeeper do
  @moduledoc """
  Keeps the claim of a completion alive while it runs (CU31): a process that renews it every third of its
  life and ends with the completion, or with the process that completes, so the claim of one that died runs
  out by itself. It fences nothing: whoever commits checks the claim again.
  """
  alias Tejente.Knowledge.Shared.Application.Deps

  @type claim :: %{upload: String.t(), holder: String.t(), seconds: number()}

  @spec start(Deps.t(), claim()) :: pid()
  def start(%Deps{} = d, claim) do
    owner = self()
    every = max(trunc(claim.seconds * 1000 / 3), 50)

    {:ok, pid} =
      Task.start(fn ->
        ref = Process.monitor(owner)
        keep(d, claim, ref, every)
      end)

    pid
  end

  @doc "Ends the keeper, once a renewal under way is over."
  @spec stop(pid()) :: :ok
  def stop(pid) do
    ref = Process.monitor(pid)
    send(pid, :stop)

    receive do
      {:DOWN, ^ref, :process, _, _} -> :ok
    end
  end

  defp keep(d, claim, owner, every) do
    receive do
      :stop -> :ok
      {:DOWN, ^owner, :process, _, _} -> :ok
    after
      every ->
        renew(d, claim)
        keep(d, claim, owner, every)
    end
  end

  # a renewal that fails is tried again at the next turn, and whoever commits finds out if the claim was lost
  defp renew(d, claim) do
    d.upload_claims.renew(d.scope, claim.upload, claim.holder, claim.seconds)
  catch
    _, _ -> false
  end
end
