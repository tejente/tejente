defmodule Tejente.Knowledge.ExternalSystems.Application.Deliver do
  @moduledoc """
  XN9-XN11: the process that sends the notices, once per network and run. It drops what is past its 48 hours,
  forgets the log older than 30 days and sends each system what waits for it.

  Each system is sent on its own, so one that answers slowly or not at all delays no other. A notice it
  refuses (an answer that is not 2xx, 5xx, 429 or 408) does not stop the next one; one that finds it down, or
  cannot be sent at all, leaves the rest of its notices for the next run. A success brings forward what found
  it down, and what was never tried goes before what was. Only the calls run apart, at most ten at once: the
  run itself does all the reading and writing, so it takes one connection of the pool however many systems
  there are (TN14). A notice is held while it is out, so two servers
  never send the same one, and whoever dies frees it when the hold ends: it may then arrive twice.

  Before each one the system and the area of the case are read again, the case is composed as it is then and
  the call is made with no transaction open. What the logger is given is the kind of an error and ids.
  """
  alias Tejente.Knowledge.ExternalSystems.Application.{Notice, PhaseStart, Unanswered}
  alias Tejente.Knowledge.ExternalSystems.Domain.{Delivery, ExternalSystem, Message}
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}

  require Logger

  @keep_days 30
  # longer than a call may take
  @lease_seconds 60
  # no more of one system in a run, and none begun after this long
  @per_system 20
  @send_seconds 30
  @at_once 10

  @spec run(Deps.t(), map()) :: {:ok, %{sent: non_neg_integer(), failed: non_neg_integer()}}
  def run(%Deps{} = d, _opts \\ %{}) do
    now = Context.now(d)

    write(d, fn tx ->
      :ok = d.deliveries.expire(tx, now)
      :ok = d.deliveries.requeue_unlinked(tx, now)
      d.deliveries.purge(tx, DateTime.add(now, -@keep_days, :day))
    end)

    # what is composed, dropped and told below is decided with the configuration of now (PF13)
    {d, systems} = Deps.deciding(d, & &1.deliveries.due(&1.scope, now))
    run = %{d: d, deadline: System.monotonic_time(:second) + @send_seconds}
    # {system, how many of it were sent in this run}
    waiting = Enum.map(systems, &{&1, 0})

    result = pump(run, waiting, %{}, %{sent: 0, failed: 0})
    # after the calls, so what was just dropped is told in this run
    :ok = Unanswered.run(d)

    {:ok, result}
  end

  # starts calls while there is room, then settles whichever answers first
  defp pump(run, [{system_id, sent} | waiting], out, result) when map_size(out) < @at_once do
    case next(run, system_id, sent) do
      nil ->
        pump(run, waiting, out, result)

      {%Task{ref: ref}, delivery} ->
        pump(run, waiting, Map.put(out, ref, {delivery, sent}), result)

      {:now, delivery, outcome} ->
        {again, result} = settle(run.d, delivery, outcome, sent, result)
        pump(run, again ++ waiting, out, result)
    end
  end

  defp pump(_run, [], out, result) when map_size(out) == 0, do: result

  defp pump(run, waiting, out, result) do
    receive do
      {ref, outcome} when is_map_key(out, ref) ->
        Process.demonitor(ref, [:flush])
        {{delivery, sent}, out} = Map.pop(out, ref)
        {again, result} = settle(run.d, delivery, outcome, sent, result)
        # a system keeps its turn until it has nothing left or fails
        pump(run, again ++ waiting, out, result)
    end
  end

  defp next(run, system_id, sent) do
    d = run.d

    if sent >= @per_system or System.monotonic_time(:second) > run.deadline do
      nil
    else
      now = Context.now(d)
      lease = DateTime.add(now, @lease_seconds, :second)

      case write(d, &d.deliveries.claim(&1, system_id, now, lease)) do
        nil -> nil
        delivery -> call(d, delivery)
      end
    end
  end

  defp write(d, fun), do: d.uow.in_areas(d.scope, [], fun)

  # reads and composes here; only the call itself goes apart, with no connection held
  defp call(d, delivery) do
    system = d.external_systems.get(d.scope, delivery.system_id)
    endpoint = system && ExternalSystem.in_use(system)

    case endpoint do
      nil -> {:now, delivery, {:drop, :disabled}}
      %{url: url, secret: secret} when url == nil or secret == nil -> unreadable(delivery)
      endpoint -> compose_and_send(d, delivery, endpoint)
    end
  rescue
    exception -> {:now, delivery, errored(d, delivery, exception)}
  end

  defp unreadable(delivery), do: {:now, delivery, {:fail, :unreadable, nil}}

  defp compose_and_send(d, delivery, endpoint) do
    case Notice.compose(d, delivery, endpoint) do
      :dropped ->
        {:now, delivery, {:drop, :area}}

      {:ok, body} ->
        message = %Message{
          url: endpoint.url,
          secret: endpoint.secret,
          id: delivery.id,
          at: Context.now(d),
          body: body
        }

        {Task.async(fn -> post(d, delivery, message) end), delivery}
    end
  end

  defp post(d, delivery, message) do
    case d.webhooks.deliver(d.scope, message) do
      {:ok, status} when status in 200..299 -> {:delivered, status, message.at}
      {:ok, status} -> {:fail, :http, status}
      {:error, _reason} -> {:fail, :unreachable, nil}
    end
  rescue
    exception -> errored(d, delivery, exception)
  end

  # only the kind and the ids: a message may quote the case or the address
  defp errored(d, delivery, exception) do
    Logger.warning(
      "external notice not sent: #{inspect(exception.__struct__)} " <>
        "(#{delivery.id} to #{delivery.system_id} in #{d.scope.network_id})"
    )

    {:fail, :error, nil}
  end

  # {what goes back to wait its turn, the counts}
  defp settle(d, delivery, {:delivered, status, sent_at}, sent, result) do
    now = Context.now(d)
    # the work of a phase starts with its delivery, under the lock of its area (ADR-143)
    areas = if Delivery.phase?(delivery), do: [delivery.area], else: []

    d.uow.in_areas(d.scope, areas, fn tx ->
      :ok = d.deliveries.finish(tx, Delivery.delivered(delivery, status, now, sent_at))
      :ok = PhaseStart.run(d, tx, delivery, now)
      # it answers: what waits for it need not wait longer
      d.deliveries.hurry(tx, delivery.system_id, now)
    end)

    {[{delivery.system_id, sent + 1}], Map.update!(result, :sent, &(&1 + 1))}
  end

  defp settle(d, delivery, {:drop, why}, sent, result) do
    write(d, &d.deliveries.finish(&1, Delivery.dropped(delivery, why, Context.now(d))))
    {[{delivery.system_id, sent}], result}
  end

  defp settle(d, delivery, {:fail, why, status}, sent, result) do
    write(d, &d.deliveries.finish(&1, Delivery.failed(delivery, why, status, Context.now(d))))

    # it answered and refused this one: the next goes on, and counts for the limit of the run
    again =
      if why == :http and not Delivery.down?(why, status),
        do: [{delivery.system_id, sent + 1}],
        else: []

    {again, Map.update!(result, :failed, &(&1 + 1))}
  end
end
