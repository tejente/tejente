defmodule TejenteWeb.Mcp.Deliveries do
  @moduledoc """
  Which server delivers each webhook subscription (MC26-MC29, ADR-112). The row of a subscription is held
  by one server under a lease; this process renews the leases of its own, takes the rows nobody holds,
  starts and stops the deliveries of `phantom_mcp` to match, and releases everything on an orderly stop.

  The round that renews and claims only talks to the database. The deliveries it finds missing are started
  apart, a few at a time, so no number of them, nor a slow one, delays the renewal. Both run in processes
  linked to this one.

  The router calls `subscribe/4` and `unsubscribe/4`, so both work on whichever server gets them.

  `config :tejente_web, TejenteWeb.Mcp.Deliveries`: `lease_ms`, `renew_ms` (between rounds), `stop_ms`
  (without renewing for this long, a server stops its deliveries; below `lease_ms`), `start_concurrency`,
  `start_timeout_ms`, `hand_off_ms` (the orderly stop) and `on_start` (tests: a function of the id, run
  before a delivery is started).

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
  alias TejenteWeb.Mcp.WebhookStore

  require Logger

  # The delivery processes of this server (`{:delivery, id}`, their lease), the ids being refreshed or
  # subscribed, and what has been read for a delivery about to start (`{:prepared, id}`).
  @registry TejenteWeb.Mcp.DeliveryRegistry
  @router TejenteWeb.Mcp.Router
  @defaults %{
    lease_ms: 30_000,
    renew_ms: 10_000,
    stop_ms: 25_000,
    start_concurrency: 4,
    start_timeout_ms: 15_000,
    hand_off_ms: 7_000,
    on_start: nil
  }
  @max_wait 32
  @retries 2

  @doc "The registry `start_link/1` and the store need, started before the endpoint serves."
  def registry_spec, do: {Registry, keys: :duplicate, name: @registry}

  @doc "Names this server anew: the holder of its rows. Called once when the application starts."
  def new_boot do
    owner = Base.url_encode64(:crypto.strong_rand_bytes(12), padding: false)
    :persistent_term.put(__MODULE__, owner)
    :persistent_term.put({__MODULE__, :epoch}, :atomics.new(1, []))
  end

  def owner, do: :persistent_term.get(__MODULE__)

  @doc "Grows each time this server stops all its deliveries: what was read before is not started."
  def epoch, do: :atomics.get(:persistent_term.get({__MODULE__, :epoch}), 1)
  defp next_epoch, do: :atomics.add(:persistent_term.get({__MODULE__, :epoch}), 1, 1)

  def setting(key),
    do: Keyword.get(Application.get_env(:tejente_web, __MODULE__, []), key, @defaults[key])

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc "Runs one round now and answers when it and the starts it asked for are done (tests)."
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

  @doc """
  Records that the calling delivery has removed the row of `id` itself (MC36), so what the library deletes
  next for it is nothing: a subscription made again since then has the same id.
  """
  def ended(id), do: Process.put({__MODULE__, :ended, id}, true)

  @doc "Whether the calling process has removed the row of `id` (`ended/1`)."
  def ended?(id), do: Process.get({__MODULE__, :ended, id}, false)

  @doc """
  What a start has read for the delivery of `id` that is starting, with the epoch it was read in. None while a
  request for `id` is being handled, which may have changed the row since.
  """
  def prepared(id) do
    with [] <- Registry.lookup(@registry, {:requesting, id}),
         [{_pid, prepared} | _] <- Registry.lookup(@registry, {:prepared, id}) do
      prepared
    else
      _ -> nil
    end
  end

  defp local(id), do: Registry.lookup(@registry, {:delivery, id})

  defp all_local do
    Registry.select(@registry, [
      {{{:delivery, :"$1"}, :"$2", :"$3"}, [], [{{:"$1", :"$2", :"$3"}}]}
    ])
  end

  # Not through the supervisor, which may be busy starting one. A `:shutdown` exit is not restarted.
  defp stop(pid) do
    ref = Process.monitor(pid)
    Process.exit(pid, :shutdown)

    receive do
      {:DOWN, ^ref, :process, _, _} -> :ok
    after
      5_000 -> :ok
    end
  end

  defp stop_local(id), do: Enum.each(local(id), fn {pid, _lease} -> stop(pid) end)

  @doc """
  Whether a delivery may post what it has just read: its lease still holds the row and no refresh is
  being applied to it. Without an answer of the database, it may not.
  """
  def may_post?(%{id: id} = lease),
    do: Registry.lookup(@registry, {:refreshing, id}) == [] and holds?(lease)

  defp holds?(lease) do
    EventSubscriptions.holds?(lease.network, lease.id, lease)
  rescue
    _ -> false
  catch
    :exit, _ -> false
  end

  # -- the requests -----------------------------------------------------------------

  @doc """
  `events/subscribe` on this server. When the subscription is held elsewhere (or by nobody), it is taken and
  started here from what is saved, so the library finds a delivery and refreshes it, as with one server. It is
  answered as done only when the row holds the secret and expiry asked for.
  """
  def subscribe(router, params, %Session{} = session, handle) do
    case target(router, params, session, &authorized?/4) do
      {:ok, network, id} ->
        asked = %{
          network: network,
          id: id,
          secret: params["delivery"]["secret"],
          key: WebhookStore.key_of(session.assigns)
        }

        attempt(router, asked, session, handle, @retries)

      :error ->
        handle.()
    end
  end

  # A write lost to another server (a refresh at the same time there, or a delivery still starting here) is
  # made again. The library asks the delivery with a call whose arguments carry the secret: an exit must not
  # reach a crash report.
  defp attempt(router, asked, session, handle, retries) do
    with {:reply, answer, _} = reply <- requested(router, asked, session.principal, handle) do
      case saved(asked, session.principal, answer) do
        :ok -> subscribed(asked.id, reply)
        :stale when retries > 0 -> attempt(router, asked, session, handle, retries - 1)
        _lost -> try_again(session)
      end
    end
  catch
    :exit, _reason ->
      if retries > 0,
        do: attempt(router, asked, session, handle, retries - 1),
        else: try_again(session)
  end

  # what failed to start before has nothing to wait for now
  defp subscribed(id, reply) do
    GenServer.cast(__MODULE__, {:subscribed, id})
    reply
  end

  defp try_again(session),
    do: {:error, Request.internal_error("Could not subscribe; try again"), session}

  # A row that is gone was unsubscribed meanwhile: it is not made again.
  defp saved(%{network: network, id: id, secret: secret}, principal, answer) do
    case EventSubscriptions.fetch(id) do
      {:ok, %{network_id: ^network, principal: ^principal} = row} ->
        if row.secret == secret and same_expiry?(row.refresh_before, answer[:refreshBefore]),
          do: :ok,
          else: :stale

      _ ->
        :gone
    end
  end

  defp same_expiry?(nil, nil), do: true
  defp same_expiry?(nil, _asked), do: false
  defp same_expiry?(_saved, nil), do: false

  defp same_expiry?(saved, asked) do
    {:ok, asked, _} = DateTime.from_iso8601(asked)
    DateTime.compare(saved, asked) == :eq
  end

  defp requested(router, %{id: id} = asked, principal, handle) do
    {:ok, _} = Registry.register(@registry, {:requesting, id}, nil)

    try do
      refreshed(router, asked, principal, handle)
    after
      Registry.unregister(@registry, {:requesting, id})
    end
  end

  defp refreshed(router, %{network: network, id: id} = asked, principal, handle) do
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
          do: rekeyed(asked, principal, handle),
          else: moved_here(router, asked, principal, handle)
    end
  end

  # MC36 (ADR-124): the row holds the new key before the library applies the refresh, so no delivery, here or
  # on another server, ends it for the old one from then on. A refused refresh puts the old one back.
  defp rekeyed(%{network: network, id: id, key: key}, principal, handle) do
    written = EventSubscriptions.rekey(network, id, principal, key)

    case handle.() do
      {:reply, _, _} = reply ->
        reply

      refused ->
        with {previous, version} <- written,
             do: EventSubscriptions.restore_key(network, id, version, previous)

        refused
    end
  end

  defp held_here?(%{owner: owner, live: live, generation: generation}, id),
    do:
      live and owner == owner() and
        Enum.any?(local(id), fn {_pid, lease} -> lease.generation == generation end)

  # Until the library has refreshed it, the new delivery posts nothing: it would sign with the old secret.
  defp moved_here(router, %{network: network, id: id} = asked, principal, handle) do
    {:ok, _} = Registry.register(@registry, {:refreshing, id}, nil)

    try do
      EventSubscriptions.adopt(network, id, owner(), setting(:lease_ms))
      stop_local(id)

      # once the row is this server's, so that taking it does not count as a write since the new key
      rekeyed(asked, principal, fn ->
        Delivery.start(router, id)
        handle.()
      end)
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
         args when is_map(args) <- arguments(params),
         {:ok, args} <- JSONSchema.maybe_validate(event.input_schema, args),
         true <- allowed?.(router, event, args, session) do
      {:ok, session.assigns.network, Webhook.derive_id(router, principal, url, event.name, args)}
    else
      _ -> :error
    end
  end

  defp target(_router, _params, _session, _allowed?), do: :error

  # as the library: only a missing value is no arguments
  defp arguments(params) do
    case params["arguments"] do
      nil -> %{}
      arguments -> arguments
    end
  end

  defp authorized?(router, event, args, session),
    do: Phantom.Router.authorize_event_subscription(router, event, args, session) == :ok

  # -- the coordinator --------------------------------------------------------------

  @impl true
  def init(_opts) do
    Process.flag(:trap_exit, true)
    send(self(), :tick)

    state = %{
      round: nil,
      rounds: 0,
      starting: %{},
      queue: :queue.new(),
      queued: MapSet.new(),
      backoff: %{},
      waiting: [],
      deadline: now() + setting(:stop_ms),
      check: nil
    }

    {:ok, watch(state)}
  end

  @impl true
  def handle_call(:sync, from, state) do
    state = stop_round(state)
    {:noreply, start_round(%{state | waiting: [from | state.waiting]})}
  end

  @impl true
  def handle_cast({:subscribed, id}, state),
    do: {:noreply, %{state | backoff: Map.delete(state.backoff, id)}}

  @impl true
  def handle_info(:tick, state) do
    Process.send_after(self(), :tick, setting(:renew_ms))
    {:noreply, next_round(state)}
  end

  # What was renewed moves the deadline at once, whatever the rest of the round takes.
  def handle_info({:renewed, pid, started_at, local, held}, %{round: {pid, _}} = state) do
    for {id, delivery, lease} <- local,
        get_in(held, [id, :generation]) != lease.generation,
        do: stop(delivery)

    state = watch(%{state | deadline: started_at + setting(:stop_ms)})
    {:noreply, state |> enqueue(alive(held)) |> pump()}
  end

  def handle_info({:EXIT, pid, result}, %{round: {pid, _}} = state),
    do: {:noreply, %{state | round: nil} |> round_over(result) |> pump() |> answer()}

  def handle_info({:EXIT, pid, result}, state) do
    case Map.pop(state.starting, pid) do
      {nil, _} ->
        {:noreply, state}

      {{id, timer}, starting} ->
        :erlang.cancel_timer(timer)
        state = %{state | starting: starting}
        {:noreply, state |> start_over(id, result) |> pump() |> answer()}
    end
  end

  # One that does not end gives its place to the others.
  def handle_info({:timeout, timer, {:slow, pid}}, state) do
    case state.starting do
      %{^pid => {_id, ^timer}} -> Process.exit(pid, :kill)
      _ -> :ok
    end

    {:noreply, state}
  end

  # The deadline: what could not be renewed is stopped before another server may take it.
  def handle_info({:timeout, timer, :check}, %{check: timer} = state) do
    state = %{state | check: nil}

    if now() >= state.deadline do
      next_epoch()
      state = state |> stop_starts() |> forget_queue()
      stop_all(all_local())
      {:noreply, answer(watch(%{state | deadline: now() + setting(:stop_ms)}))}
    else
      {:noreply, watch(state)}
    end
  end

  def handle_info(_message, state), do: {:noreply, state}

  @impl true
  def terminate(_reason, state) do
    next_epoch()
    state |> stop_round() |> stop_starts()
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

  defp answer(%{round: nil, starting: starting, waiting: [_ | _] = waiting} = state)
       when map_size(starting) == 0 do
    if :queue.is_empty(state.queue) do
      Enum.each(waiting, &GenServer.reply(&1, :ok))
      %{state | waiting: []}
    else
      state
    end
  end

  defp answer(state), do: state

  # One round at a time; one the database never answers is given up.
  defp next_round(%{round: nil} = state), do: start_round(state)

  defp next_round(%{round: {_, since}} = state) do
    if now() - since > setting(:lease_ms),
      do: state |> stop_round() |> start_round(),
      else: state
  end

  defp start_round(state) do
    number = state.rounds + 1
    skip = for {id, {until, _}} <- state.backoff, number <= until, into: MapSet.new(), do: id
    parent = self()
    pid = spawn_link(fn -> exit(round_of(parent, skip)) end)
    %{state | round: {pid, now()}, rounds: number}
  end

  defp stop_round(%{round: nil} = state), do: state

  defp stop_round(%{round: {pid, _}} = state) do
    kill(pid)
    %{state | round: nil}
  end

  defp stop_starts(state) do
    Enum.each(state.starting, fn {pid, {_id, timer}} ->
      :erlang.cancel_timer(timer)
      kill(pid)
    end)

    %{state | starting: %{}}
  end

  defp kill(pid) do
    Process.exit(pid, :kill)

    receive do
      {:EXIT, ^pid, _} -> :ok
    end
  end

  defp forget_queue(state), do: %{state | queue: :queue.new(), queued: MapSet.new()}

  defp round_over(state, {:done, held, ended}) do
    Enum.each(ended, &stop_local/1)
    enqueue(state, alive(held))
  end

  defp round_over(state, {:failed, what}) do
    Logger.warning("MCP webhooks: could not renew the leases (#{inspect(what)})")
    state
  end

  defp round_over(state, _killed), do: state

  # -- the starts -------------------------------------------------------------------

  # An expired subscription is never started, only removed.
  defp alive(held), do: for({id, %{expired: false}} <- held, do: id)

  # The rows held and not delivered wait their turn, unless one is being started or just failed.
  defp enqueue(state, ids) do
    busy = MapSet.new(state.starting, fn {_pid, {id, _}} -> id end)

    Enum.reduce(ids, state, fn id, state ->
      if MapSet.member?(state.queued, id) or MapSet.member?(busy, id) or waits?(state, id) or
           local(id) != [],
         do: state,
         else: %{
           state
           | queue: :queue.in(id, state.queue),
             queued: MapSet.put(state.queued, id)
         }
    end)
  end

  defp waits?(state, id) do
    case state.backoff do
      %{^id => {until, _}} -> state.rounds <= until
      _ -> false
    end
  end

  defp pump(state) do
    with true <- map_size(state.starting) < setting(:start_concurrency),
         true <- now() < state.deadline,
         {{:value, id}, queue} <- :queue.out(state.queue) do
      state = %{state | queue: queue, queued: MapSet.delete(state.queued, id)}
      pump(if local(id) == [], do: start_one(state, id), else: state)
    else
      _ -> state
    end
  end

  defp start_one(state, id) do
    epoch = epoch()
    pid = spawn_link(fn -> exit(start(id, epoch)) end)
    timer = :erlang.start_timer(setting(:start_timeout_ms), self(), {:slow, pid})
    put_in(state.starting[pid], {id, timer})
  end

  # What did not start is released by the next round, and claimed again after 1, 2, 4... of them.
  defp start_over(state, id, result) when result in [:started, :gone],
    do: %{state | backoff: Map.delete(state.backoff, id)}

  defp start_over(state, id, _failed) do
    interval =
      case state.backoff do
        %{^id => {_, interval}} -> min(interval * 2, @max_wait)
        _ -> 1
      end

    put_in(state.backoff[id], {state.rounds + 1 + interval, interval})
  end

  # In a process of its own. What the delivery needs is read here, not in its `init`, which the supervisor of
  # the library runs one at a time.
  defp start(id, epoch) do
    case WebhookStore.prepare(@router, id) do
      {:ok, subscription} ->
        if hook = setting(:on_start), do: hook.(id)
        {:ok, _} = Registry.register(@registry, {:prepared, id}, {subscription, epoch})
        keep_or_stop(Delivery.start(@router, id), id, epoch)

      :gone ->
        :gone

      :error ->
        :failed
    end
  rescue
    _ -> :failed
  catch
    :exit, _ -> :failed
  end

  # The row may have been unsubscribed, taken or left to run out while the delivery was starting.
  defp keep_or_stop({:ok, pid}, id, epoch) do
    lease = Enum.find_value(local(id), fn {delivery, lease} -> delivery == pid && lease end)

    if lease && epoch == epoch() && holds?(lease) do
      :started
    else
      stop(pid)
      :gone
    end
  end

  defp keep_or_stop(_not_started, id, _epoch),
    do: if(local(id) == [], do: :failed, else: :started)

  # -- the round --------------------------------------------------------------------

  # Only the kind of failure goes out: a message could carry the parameters of a query.
  defp round_of(parent, skip) do
    run(parent, skip)
  rescue
    exception -> {:failed, exception.__struct__}
  catch
    :exit, _ -> {:failed, :exit}
  end

  # Renews what is mine, says so, and then takes what is free. Rows are `id => %{network_id, name, generation,
  # expired}`; those in `skip` did not start here and are left for another server.
  defp run(parent, skip) do
    started_at = now()
    local = all_local()
    delivering = MapSet.new(local, &elem(&1, 0))
    me = owner()
    lease_ms = setting(:lease_ms)
    {mine, free} = me |> EventSubscriptions.candidates() |> Enum.split_with(&(&1.owner == me))

    # a subscribe may have arrived since the two lists were read: `idle?` sees it while it runs or once it
    # has started its delivery, and the generation in the release sees one that takes the row after this
    {given_up, mine} =
      Enum.split_with(
        mine,
        &(MapSet.member?(skip, &1.id) and not MapSet.member?(delivering, &1.id) and idle?(&1.id))
      )

    for {network, rows} <- Enum.group_by(given_up, & &1.network_id),
        do: EventSubscriptions.release(network, me, Enum.map(rows, &{&1.id, &1.generation}))

    rows = Map.new(mine, &{&1.id, &1})

    renewed =
      for network <- mine |> Enum.map(& &1.network_id) |> Enum.uniq(),
          {id, generation} <- EventSubscriptions.renew(network, me, lease_ms),
          into: %{} do
        # one subscribed here after the list was read is left as it is
        row = Map.get(rows, id, %{network_id: network, name: nil, expired: false})
        {id, Map.put(row, :generation, generation)}
      end

    send(parent, {:renewed, self(), started_at, local, renewed})

    free = Enum.reject(free, &MapSet.member?(skip, &1.id))
    by_id = Map.new(free, &{&1.id, &1})

    claimed =
      for {network, rows} <- Enum.group_by(free, & &1.network_id),
          {id, generation} <-
            EventSubscriptions.claim(network, Enum.map(rows, & &1.id), me, lease_ms),
          into: %{},
          do: {id, Map.put(by_id[id], :generation, generation)}

    held = Map.merge(renewed, claimed)
    expired = remove_expired(held, delivering)
    held = Map.drop(held, expired)
    ended = for {id, row} <- held, gone_type?(row), do: remove(id, row)
    {:done, Map.drop(held, ended), ended}
  end

  # As the restore of one server did: expired ones and those of a type that is gone are removed. An expired
  # one with a delivery is left to it. Only what is still expired goes, not one subscribed again since it was
  # read, and no delivery is stopped for it: there was none.
  defp remove_expired(held, delivering) do
    for {id, %{expired: true} = row} <- held, not MapSet.member?(delivering, id) do
      EventSubscriptions.delete(row.network_id, id, :expired)
      id
    end
  end

  defp gone_type?(%{name: name}),
    do: name != nil and Event.fetch_type(@router, name) == :error

  defp idle?(id), do: Registry.lookup(@registry, {:requesting, id}) == [] and local(id) == []

  defp remove(id, row) do
    lease = %{owner: owner(), generation: row.generation}
    EventSubscriptions.delete(row.network_id, id, {:lease, lease})
    id
  end

  # -- the orderly stop -------------------------------------------------------------

  # Every delivery finishes its posts in flight and saves its cursor, all at once and within `hand_off_ms`
  # in all; one that has not is stopped. The release must fit in what is left of the shutdown.
  defp hand_off do
    deadline = now() + setting(:hand_off_ms)

    helpers =
      for {_id, pid, _lease} <- all_local() do
        spawn_monitor(fn ->
          try do
            Delivery.hand_off(pid)
          catch
            :exit, _ -> :ok
          end
        end)
      end

    Enum.each(helpers, fn {helper, ref} ->
      receive do
        {:DOWN, ^ref, :process, _, _} -> :ok
      after
        max(deadline - now(), 0) -> Process.exit(helper, :kill)
      end
    end)

    Enum.each(all_local(), fn {_id, pid, _lease} -> stop(pid) end)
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
