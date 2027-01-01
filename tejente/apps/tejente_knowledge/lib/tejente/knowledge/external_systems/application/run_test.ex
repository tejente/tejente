defmodule Tejente.Knowledge.ExternalSystems.Application.RunTest do
  @moduledoc """
  XS5, XS6: sends a signed test to the address that waits for it, whose PIN was given. Only an answer 200 makes
  the system active. `cmd`: `id`. Returns `%{system, outcome}`, `outcome` being `%{result, status}`: `:ok`,
  `:status` (another answer), why nothing answered, or `:changed` when the system is no longer what was tested.

  The call is made with no transaction open; after it, the administrator, the address, the secret and the state
  are looked at again.
  """
  alias Tejente.Knowledge.ExternalSystems.Application.{Confirmed, Support}
  alias Tejente.Knowledge.ExternalSystems.Domain.{ExternalSystem, Message}
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}

  @tests_per_hour 10

  @doc "The tests a system may be sent in an hour, whichever use case sends them."
  def tests_per_hour, do: @tests_per_hour

  @doc "The signed test for `endpoint`: it carries no data of the network."
  def message(%Deps{} = d, endpoint) do
    id = "msg_" <> Base.url_encode64(:crypto.strong_rand_bytes(18), padding: false)
    at = Context.now(d)
    body = JSON.encode!(%{type: "test", id: id, timestamp: DateTime.to_iso8601(at)})
    %Message{url: endpoint.url, secret: endpoint.secret, id: id, at: at, body: body}
  end

  def run(%Deps{} = d, actor, cmd) do
    Context.run(fn ->
      _ = Support.admin!(d, actor)
      :ok = Context.writable!(d)
      tested = Support.transaction(d, &take(d, &1, cmd[:id]))
      outcome = send_test(d, tested)

      admin = Support.admin!(d, actor)
      :ok = Context.writable!(d)

      {answer, was_waiting?} =
        Support.transaction(d, &close(d, &1, admin, cmd[:id], tested, outcome))

      # what an imported network had open for it is told now, and not before (ADR-158)
      if was_waiting?, do: :ok = Confirmed.tell_open(d, cmd[:id])
      answer
    end)
  end

  defp take(d, tx, id) do
    system = Support.must(d, tx, id)

    if system.disabled or system.draft == nil or system.draft.pin_at == nil,
      do: Context.fail!(:invalid_transition, "That system waits for no test")

    case ExternalSystem.take_test(system, Context.now(d), @tests_per_hour) do
      {:ok, counted} ->
        :ok = d.external_systems.update(tx, counted)
        system.draft

      :limit ->
        Context.fail!(:rate_limited, "Too many tests")
    end
  end

  # values that can no longer be read are not sent
  defp send_test(_d, %{url: url, secret: secret}) when url == nil or secret == nil,
    do: %{result: :unreadable, status: nil}

  defp send_test(d, tested) do
    case d.webhooks.deliver(d.scope, message(d, tested)) do
      {:ok, 200} -> %{result: :ok, status: 200}
      {:ok, status} -> %{result: :status, status: status}
      {:error, reason} -> %{result: reason, status: nil}
    end
  end

  defp close(d, tx, admin, id, tested, outcome) do
    system = Support.must(d, tx, id)

    if ExternalSystem.still_tested?(system, tested) do
      system = %{system | last_test: Map.put(outcome, :at, Context.now(d))}
      settled = settle(d, tx, system, admin, outcome)
      :ok = d.external_systems.update(tx, settled)
      confirmed? = system.waits_confirmation and not settled.waits_confirmation
      {%{system: ExternalSystem.redact(settled), outcome: outcome}, confirmed?}
    else
      {%{system: ExternalSystem.redact(system), outcome: %{result: :changed, status: nil}}, false}
    end
  end

  defp settle(d, tx, system, admin, %{result: :ok}) do
    :ok = Support.log(d, tx, system, :confirmed, admin.actor_id)
    ExternalSystem.activate(system)
  end

  defp settle(_d, _tx, system, _admin, _outcome), do: system
end
