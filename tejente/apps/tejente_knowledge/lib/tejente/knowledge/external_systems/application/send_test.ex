defmodule Tejente.Knowledge.ExternalSystems.Application.SendTest do
  @moduledoc """
  XN12: sends the signed test to the address in use of a system, to see that it is received. `cmd`: `id`.
  Returns `%{outcome}`, `outcome` being `%{result, status}`: `:ok` for any 2xx, `:status`, or why nothing
  answered. It counts towards the tests of the system in an hour and changes nothing else of it.
  """
  alias Tejente.Knowledge.ExternalSystems.Application.{RunTest, Support}
  alias Tejente.Knowledge.ExternalSystems.Domain.ExternalSystem
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}

  def run(%Deps{} = d, actor, cmd) do
    Context.run(fn ->
      _ = Support.admin!(d, actor)
      :ok = Context.writable!(d)
      endpoint = Support.transaction(d, &take(d, &1, cmd[:id]))
      %{outcome: outcome(d, endpoint)}
    end)
  end

  defp take(d, tx, id) do
    system = Support.must(d, tx, id)
    endpoint = ExternalSystem.in_use(system)

    if endpoint == nil,
      do: Context.fail!(:invalid_transition, "That system receives nothing yet")

    case ExternalSystem.take_test(system, Context.now(d), RunTest.tests_per_hour()) do
      {:ok, counted} ->
        :ok = d.external_systems.update(tx, counted)
        endpoint

      :limit ->
        Context.fail!(:rate_limited, "Too many tests")
    end
  end

  defp outcome(_d, %{url: url, secret: secret}) when url == nil or secret == nil,
    do: %{result: :unreadable, status: nil}

  defp outcome(d, endpoint) do
    case d.webhooks.deliver(d.scope, RunTest.message(d, endpoint)) do
      {:ok, status} when status in 200..299 -> %{result: :ok, status: status}
      {:ok, status} -> %{result: :status, status: status}
      {:error, reason} -> %{result: reason, status: nil}
    end
  end
end
