defmodule Tejente.Knowledge.ExternalSystems.Application.Deliver do
  @moduledoc """
  XN9-XN11: the process that sends the notices, once per network and run. It drops what is past its 48 hours,
  forgets the log older than 30 days and sends each system what waits for it.

  Each system is sent on its own, so one that answers slowly or not at all delays no other; after its first
  failure the rest of its notices wait for the next run. A notice is held while it is out, so two servers
  never send the same one, and whoever dies frees it when the hold ends: it may then arrive twice.

  Before each one the system and the area of the case are read again, the case is composed as it is then and
  the call is made with no transaction open. What the logger is given is the kind of an error and ids.
  """
  alias Tejente.Knowledge.ExternalSystems.Application.Notice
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
      d.deliveries.purge(tx, DateTime.add(now, -@keep_days, :day))
    end)

    deadline = System.monotonic_time(:second) + @send_seconds

    result =
      d.scope
      |> d.deliveries.due(now)
      |> Task.async_stream(&send_system(d, &1, deadline),
        max_concurrency: @at_once,
        timeout: :infinity,
        ordered: false
      )
      |> Enum.reduce(%{sent: 0, failed: 0}, fn {:ok, one}, all ->
        Map.merge(all, one, fn _, a, b -> a + b end)
      end)

    {:ok, result}
  end

  defp write(d, fun), do: d.uow.in_areas(d.scope, [], fun)

  defp send_system(d, system_id, deadline, count \\ %{sent: 0, failed: 0}) do
    if count.sent >= @per_system or System.monotonic_time(:second) > deadline do
      count
    else
      now = Context.now(d)
      lease = DateTime.add(now, @lease_seconds, :second)

      case write(d, &d.deliveries.claim(&1, system_id, now, lease)) do
        nil -> count
        delivery -> settle(d, delivery, attempt(d, delivery), deadline, count)
      end
    end
  end

  defp attempt(d, delivery) do
    system = d.external_systems.get(d.scope, delivery.system_id)
    endpoint = system && ExternalSystem.in_use(system)

    case endpoint do
      nil -> {:drop, :disabled}
      %{url: url, secret: secret} when url == nil or secret == nil -> {:fail, :unreadable, nil}
      endpoint -> compose_and_send(d, delivery, endpoint)
    end
  rescue
    exception ->
      # only the kind and the ids: a message may quote the case or the address
      Logger.warning(
        "external notice not sent: #{inspect(exception.__struct__)} " <>
          "(#{delivery.id} to #{delivery.system_id} in #{d.scope.network_id})"
      )

      {:fail, :error, nil}
  end

  defp compose_and_send(d, delivery, endpoint) do
    case Notice.compose(d, delivery, endpoint) do
      :dropped ->
        {:drop, :area}

      {:ok, body} ->
        message = %Message{
          url: endpoint.url,
          secret: endpoint.secret,
          id: delivery.id,
          at: Context.now(d),
          body: body
        }

        case d.webhooks.deliver(d.scope, message) do
          {:ok, status} when status in 200..299 -> {:delivered, status}
          {:ok, status} -> {:fail, :http, status}
          {:error, _reason} -> {:fail, :unreachable, nil}
        end
    end
  end

  defp settle(d, delivery, {:delivered, status}, deadline, count) do
    now = Context.now(d)

    write(d, fn tx ->
      :ok = d.deliveries.finish(tx, Delivery.delivered(delivery, status, now))
      # it failed before and answers now: what waits for it need not wait longer
      if delivery.attempts > 1,
        do: d.deliveries.hurry(tx, delivery.system_id, now),
        else: :ok
    end)

    send_system(d, delivery.system_id, deadline, %{count | sent: count.sent + 1})
  end

  defp settle(d, delivery, {:drop, result}, deadline, count) do
    write(d, &d.deliveries.finish(&1, Delivery.dropped(delivery, result, Context.now(d))))
    send_system(d, delivery.system_id, deadline, count)
  end

  defp settle(d, delivery, {:fail, result, status}, _deadline, count) do
    write(d, &d.deliveries.finish(&1, Delivery.failed(delivery, result, status, Context.now(d))))
    %{count | failed: count.failed + 1}
  end
end
