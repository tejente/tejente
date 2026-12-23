defmodule TejenteWeb.Mcp.Deliveries do
  @moduledoc """
  Which server delivers each webhook subscription (MC26-MC29, ADR-112). The row of a subscription is held
  by one server under a lease; this process renews the leases of its own, takes the rows nobody holds,
  starts and stops the deliveries of `phantom_mcp` to match, and releases everything on an orderly stop.
  The router calls `subscribe/4` and `unsubscribe/4`, so both work on whichever server gets them.

  `config :tejente_web, TejenteWeb.Mcp.Deliveries`: `lease_ms`, `renew_ms` (between rounds) and `stop_ms`
  (without renewing for this long, a server stops its deliveries; below `lease_ms`).

  Nothing here holds a secret.
  """
  use GenServer, shutdown: 10_000

  alias Phantom.Event
  alias Phantom.Event.Webhook
  alias Phantom.Event.Webhook.Delivery
  alias Phantom.Request
  alias Phantom.Session
  alias Phantom.Tool.JSONSchema
  alias Tejente.Knowledge.Infrastructure.EventSubscriptions

  require Logger

  # the delivery processes of this server (`{:delivery, id}`, their lease) and the ids being refreshed
  @registry TejenteWeb.Mcp.DeliveryRegistry
  @router TejenteWeb.Mcp.Router
  @defaults %{lease_ms: 30_000, renew_ms: 10_000, stop_ms: 25_000}
  @max_wait 32

  @doc "The registry `start_link/1` and the store need, started before the endpoint serves."
  def registry_spec, do: {Registry, keys: :duplicate, name: @registry}

  @doc "Names this server anew: the holder of its rows. Called once when the application starts."
  def new_boot do
    owner = Base.url_encode64(:crypto.strong_rand_bytes(12), padding: false)
    :persistent_term.put(__MODULE__, owner)
  end

  def owner, do: :persistent_term.get(__MODULE__)

  def setting(key),
    do: Keyword.get(Application.get_env(:tejente_web, __MODULE__, []), key, @defaults[key])

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc "Runs one round now and answers when it is done (tests)."
  def sync, do: GenServer.call(__MODULE__, :sync, 60_000)

  # -- the delivery processes -------------------------------------------------------

  @doc "Records that the calling process delivers `id` under `lease` (the store, as a delivery starts)."
  def started(%{id: id} = lease) do
    {:ok, _} = Registry.register(@registry, {:delivery, id}, lease)
    :ok
  end

  @doc "The lease of `id` of the calling process, when it is its delivery."
  def own_lease(id) do
    case Registry.values(@registry, {:delivery, id}, self()) do
      [lease | _] -> lease
      [] -> nil
    end
  end

  defp local(id), do: Registry.lookup(@registry, {:delivery, id})

  defp all_local do
    Registry.select(@registry, [
      {{{:delivery, :"$1"}, :"$2", :"$3"}, [], [{{:"$1", :"$2", :"$3"}}]}
    ])
  end

  defp stop(pid), do: DynamicSupervisor.terminate_child(Phantom.Event.Supervisor, pid)
  defp stop_local(id), do: Enum.each(local(id), fn {pid, _lease} -> stop(pid) end)

  @doc """
  Whether a delivery may post what it has just read: its lease still holds the row and no refresh is
  being applied to it. Without an answer of the database, it may not.
  """
  def may_post?(%{id: id} = lease) do
    Registry.lookup(@registry, {:refreshing, id}) == [] and
      EventSubscriptions.holds?(lease.network, id, lease)
  rescue
    _ -> false
  catch
    :exit, _ -> false
  end

  # -- the requests -----------------------------------------------------------------

  @doc """
  `events/subscribe` on this server. When the subscription is held elsewhere (or by nobody), it is taken and
  started here from what is saved, so the library finds a delivery and refreshes it, as with one server.
  """
  def subscribe(router, params, %Session{} = session, handle) do
    case target(router, params, session, &authorized?/4) do
      {:ok, network, id} -> attempt(router, network, id, session, handle, 1)
      :error -> handle.()
    end
  end

  # The library asks the delivery with a call whose arguments carry the secret: an exit must not reach a
  # crash report. It happens when another server takes the row in the middle of the request.
  defp attempt(router, network, id, session, handle, retries) do
    refreshed(router, network, id, session.principal, handle)
  catch
    :exit, _reason ->
      if retries > 0,
        do: attempt(router, network, id, session, handle, retries - 1),
        else: {:error, Request.internal_error("Could not subscribe; try again"), session}
  end

  defp refreshed(router, network, id, principal, handle) do
    case EventSubscriptions.state(network, id, principal) do
      nil ->
        stop_local(id)
        handle.()

      %{expired: true} ->
        EventSubscriptions.delete(network, id, :expired)
        stop_local(id)
        handle.()

      row ->
        if held_here?(row, id),
          do: handle.(),
          else: moved_here(router, network, id, handle)
    end
  end

  defp held_here?(%{owner: owner, live: live, generation: generation}, id),
    do:
      live and owner == owner() and
        Enum.any?(local(id), fn {_pid, lease} -> lease.generation == generation end)

  # Until the library has refreshed it, the new delivery posts nothing: it would sign with the old secret.
  defp moved_here(router, network, id, handle) do
    {:ok, _} = Registry.register(@registry, {:refreshing, id}, nil)

    try do
      EventSubscriptions.adopt(network, id, owner(), setting(:lease_ms))
      stop_local(id)
      Delivery.start(router, id)
      handle.()
    after
      Registry.unregister(@registry, {:refreshing, id})
      # read now instead of at the next poll
      Enum.each(local(id), fn {pid, _lease} -> send(pid, {:phantom_event, nil, nil}) end)
    end
  end

  @doc """
  `events/unsubscribe` on this server: after the library's part, the row goes, whoever holds it. The id
  and the guard are those of the caller's principal and network, so no other subscription is touched.
  """
  def unsubscribe(router, params, %Session{} = session, handle) do
    with {:reply, _result, _session} = reply <- handle.() do
      remove_requested(router, params, session)
      reply
    end
  end

  defp remove_requested(router, params, session) do
    with {:ok, network, id} <- target(router, params, session, fn _, _, _, _ -> true end) do
      EventSubscriptions.delete(network, id, {:principal, session.principal})
      stop_local(id)
    end
  end

  # The id the library derives for this request, from the same validated arguments.
  defp target(router, params, %Session{principal: principal} = session, allowed?)
       when is_binary(principal) do
    with true <- Session.stateless?(session),
         %{"name" => name, "delivery" => %{"url" => url}}
         when is_binary(name) and is_binary(url) <- params,
         {:ok, event} <- Event.fetch_type(router, session, name),
         true <- :webhook in event.delivery,
         args when is_map(args) <- params["arguments"] || %{},
         {:ok, args} <- JSONSchema.maybe_validate(event.input_schema, args),
         true <- allowed?.(router, event, args, session) do
      {:ok, session.assigns.network, Webhook.derive_id(router, principal, url, event.name, args)}
    else
      _ -> :error
    end
  end

  defp target(_router, _params, _session, _allowed?), do: :error

  defp authorized?(router, event, args, session),
    do: Phantom.Router.authorize_event_subscription(router, event, args, session) == :ok

  # -- the rounds -------------------------------------------------------------------

  @impl true
  def init(_opts) do
    Process.flag(:trap_exit, true)
    send(self(), :round)
    state = %{task: nil, backoff: %{}, deadline: now() + setting(:stop_ms), check: nil}
    {:ok, watch(state)}
  end

  @impl true
  def handle_call(:sync, _from, state) do
    state = stop_task(state)
    {:reply, :ok, finished(state, round_of(state.backoff))}
  end

  @impl true
  def handle_info(:round, state) do
    Process.send_after(self(), :round, setting(:renew_ms))
    {:noreply, start_round(state)}
  end

  def handle_info({:DOWN, ref, :process, _pid, result}, %{task: {_, ref, _}} = state),
    do: {:noreply, finished(%{state | task: nil}, result)}

  # The deadline: what could not be renewed is stopped before another server may take it.
  def handle_info({:timeout, timer, :check}, %{check: timer} = state) do
    state = %{state | check: nil}

    if now() >= state.deadline do
      stop_all(all_local())
      {:noreply, watch(%{state | deadline: now() + setting(:stop_ms)})}
    else
      {:noreply, watch(state)}
    end
  end

  def handle_info(_message, state), do: {:noreply, state}

  @impl true
  def terminate(_reason, state) do
    stop_task(state)
    hand_off()
    release()
  end

  defp stop_all([]), do: :ok

  defp stop_all(deliveries) do
    Logger.warning("MCP webhooks: leases not renewed, stopping #{length(deliveries)} deliveries")
    Enum.each(deliveries, fn {_id, pid, _lease} -> stop(pid) end)
  end

  defp watch(state) do
    if state.check, do: Process.cancel_timer(state.check)
    %{state | check: :erlang.start_timer(max(state.deadline - now(), 0), self(), :check)}
  end

  # One at a time, in a process of its own, so a database that does not answer cannot delay the deadline.
  defp start_round(%{task: nil, backoff: backoff} = state) do
    {pid, ref} = spawn_monitor(fn -> exit(round_of(backoff)) end)
    %{state | task: {pid, ref, now()}}
  end

  defp start_round(%{task: {_pid, _ref, since}} = state) do
    if now() - since > setting(:lease_ms),
      do: state |> stop_task() |> start_round(),
      else: state
  end

  defp stop_task(%{task: nil} = state), do: state

  defp stop_task(%{task: {pid, ref, _}} = state) do
    Process.exit(pid, :kill)

    receive do
      {:DOWN, ^ref, :process, _, _} -> :ok
    end

    %{state | task: nil}
  end

  defp finished(state, {:done, started_at, backoff}),
    do: watch(%{state | backoff: backoff, deadline: started_at + setting(:stop_ms)})

  defp finished(state, {:failed, what}) do
    Logger.warning("MCP webhooks: could not renew the leases (#{inspect(what)})")
    state
  end

  defp finished(state, _killed), do: state

  # Only the kind of failure goes out: a message could carry the parameters of a query.
  defp round_of(backoff) do
    started_at = now()
    {:done, started_at, run(backoff, started_at + setting(:stop_ms))}
  rescue
    exception -> {:failed, exception.__struct__}
  catch
    :exit, _ -> {:failed, :exit}
  end

  defp run(backoff, deadline) do
    local = all_local()
    held = hold()
    held = Map.reject(held, fn {id, row} -> ended?(id, row, local) end)

    for {id, pid, lease} <- local,
        get_in(held, [id, :generation]) != lease.generation,
        do: stop(pid)

    Enum.reduce(held, %{}, fn {id, _row}, next ->
      start(id, Map.get(backoff, id, {0, 1}), next, deadline)
    end)
  end

  # Renews what is mine and takes what is free: `id => %{network_id, name, generation, expired}`.
  defp hold do
    me = owner()
    lease_ms = setting(:lease_ms)
    {mine, free} = me |> EventSubscriptions.candidates() |> Enum.split_with(&(&1.owner == me))
    rows = Map.new(mine, &{&1.id, &1})

    renewed =
      for network <- mine |> Enum.map(& &1.network_id) |> Enum.uniq(),
          {id, generation} <- EventSubscriptions.renew(network, me, lease_ms),
          into: %{} do
        # one subscribed here after the list was read is left as it is
        row = Map.get(rows, id, %{network_id: network, name: nil, expired: false})
        {id, Map.put(row, :generation, generation)}
      end

    for row <- free,
        {:ok, generation} <- [EventSubscriptions.claim(row.network_id, row.id, me, lease_ms)],
        into: renewed,
        do: {row.id, %{row | generation: generation}}
  end

  # As the restore of one server did: expired ones and those of a type that is gone are removed. An expired
  # one with a delivery is left to it.
  defp ended?(id, row, local) do
    cond do
      row.expired and not List.keymember?(local, id, 0) ->
        remove(id, row)

      row.name && Event.fetch_type(@router, row.name) == :error ->
        remove(id, row)

      true ->
        false
    end
  end

  defp remove(id, row) do
    lease = %{owner: owner(), generation: row.generation}
    EventSubscriptions.delete(row.network_id, id, {:lease, lease})
    true
  end

  # One that does not start (its member is gone, its network is not active) is tried again after 1, 2, 4...
  # rounds. `next` keeps the wait of each.
  defp start(id, {wait, interval}, next, deadline) do
    cond do
      local(id) != [] ->
        next

      wait > 0 ->
        Map.put(next, id, {wait - 1, interval})

      now() >= deadline ->
        next

      true ->
        case Delivery.start(@router, id) do
          {:ok, _pid} -> next
          _ -> Map.put(next, id, {interval - 1, min(interval * 2, @max_wait)})
        end
    end
  end

  # -- the orderly stop -------------------------------------------------------------

  # Each delivery finishes its posts in flight and saves its cursor before its row is released.
  defp hand_off do
    all_local()
    |> Task.async_stream(
      fn {_id, pid, _lease} ->
        try do
          Delivery.hand_off(pid)
        catch
          :exit, _ -> :ok
        end
      end,
      max_concurrency: 100,
      timeout: 8_000,
      on_timeout: :kill_task
    )
    |> Stream.run()
  end

  defp release do
    me = owner()

    for network <-
          me
          |> EventSubscriptions.candidates()
          |> Enum.filter(&(&1.owner == me))
          |> Enum.map(& &1.network_id)
          |> Enum.uniq(),
        do: EventSubscriptions.release(network, me)

    :ok
  rescue
    # the leases run out by themselves
    exception ->
      Logger.warning("MCP webhooks: leases not released (#{inspect(exception.__struct__)})")
  catch
    :exit, _ -> :ok
  end

  defp now, do: System.monotonic_time(:millisecond)
end
