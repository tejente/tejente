defmodule Tejente.Knowledge.Test.InMemory.Env do
  @moduledoc """
  The in-memory world of one test: an Agent with the
  transactional state of every network (`db`), plus the per-test doubles (clock,
  ids, notifier, vault, usage log, scripted LLM, fetcher, question cache) and
  test hooks. Its pid is the opaque `handle` of the scope.

  Ordered collections (`Tejente.Knowledge.Test.InMemory.OMap`) keep insertion order, as
  JavaScript `Map` does: stores list in the order things were first saved.
  """
  alias Tejente.Knowledge.Test.InMemory.{Locks, OMap}

  @doc "Starts a world; `networks` maps a network id to `%{areas: [Area], actors: [actor]}`."
  def start(opts) do
    {:ok, locks} = Locks.start_link()

    state = %{
      networks: Map.new(opts[:networks], fn {id, n} -> {id, network(n)} end),
      clock: opts[:now] || ~U[2026-12-10 10:00:00.000Z],
      ids: 0,
      deliveries: [],
      notifier_fails: false,
      follow_mail: %{sent: [], failing: [], failing_item: nil, status: %{}, on_send: nil},
      llm: %{handler: fn _req -> raise "No LLM available" end, calls: [], scopes: []},
      judge: %{handler: &__MODULE__.no_verdict/2, calls: []},
      fetcher: %{},
      webhooks: %{sent: [], answer: {:ok, 200}, on_send: nil},
      admins: %{},
      embedder_model: opts[:embedder_model] || "hashing-64",
      hooks: %{before_next_lock: nil, lock_log: nil},
      locks: locks
    }

    {:ok, pid} = Agent.start_link(fn -> state end)
    pid
  end

  @doc "The default answer judge of a test world: nothing answers anything."
  def no_verdict(_question, _claim),
    do: {:ok, %{answers?: false, score: 0.0, confidence: 0.0, model: "in-memory", cached?: false}}

  def add_network(env, id, n), do: Agent.update(env, &put_in(&1, [:networks, id], network(n)))

  defp network(n) do
    %{
      areas: Map.new(n.areas, &{&1.id, &1}),
      area_ids: Enum.map(n.areas, & &1.id),
      actors: Map.new(n.actors, &{&1.id, &1}),
      # what the matrix and the visibility set by hand add to the areas (`NetworkConfig`); nothing by default
      access: n[:access] || %{},
      db: empty_db(),
      # the trays of `pending` are a derived copy, apart from the transactional db
      trays: %{},
      tray_items: %{},
      applied: 0,
      dropped: MapSet.new(),
      notes: [],
      vault: %{},
      stage: %{},
      bound: %{},
      claims_held: %{},
      storage: %{},
      storage_limit: nil,
      usage: [],
      ai_usage: [],
      questions: %{},
      verdicts: %{},
      # projection of the networks context (TN5): not part of the transactional db
      status: n[:status] || :active,
      # the vault key of the installation: true, false (none) or :other (not the one things were sealed with)
      vault_key: true
    }
  end

  def empty_db do
    %{
      claims: OMap.new(),
      gaps: OMap.new(),
      disputes: OMap.new(),
      subscriptions: OMap.new(),
      imports: OMap.new(),
      documents: OMap.new(),
      fragments: OMap.new(),
      work: OMap.new(),
      work_notes: OMap.new(),
      dependencies: OMap.new(),
      skills: OMap.new(),
      skill_versions: OMap.new(),
      skill_installs: OMap.new(),
      skill_refusals: OMap.new(),
      onboarding_choices: OMap.new(),
      pointers: OMap.new(),
      pointer_revisions: OMap.new(),
      workflows: OMap.new(),
      workflow_versions: OMap.new(),
      cases: OMap.new(),
      forms: OMap.new(),
      form_versions: OMap.new(),
      form_submissions: OMap.new(),
      form_days: %{},
      form_links: OMap.new(),
      form_link_days: %{},
      entities: OMap.new(),
      entity_types: OMap.new(),
      entity_links: [],
      pointer_links: [],
      entity_tombstones: OMap.new(),
      fragment_links: [],
      handoffs: OMap.new(),
      secrets: OMap.new(),
      secret_requests: OMap.new(),
      secret_pins: OMap.new(),
      secret_audit: [],
      external_systems: OMap.new(),
      external_system_pins: OMap.new(),
      network_exports: OMap.new(),
      export_leases: %{},
      export_events: [],
      external_system_history: [],
      external_deliveries: OMap.new(),
      external_delivery_numbers: %{},
      access_requests: OMap.new(),
      access_grants: OMap.new(),
      vectors: OMap.new(),
      lexical: OMap.new(),
      events: [],
      edges: [],
      idempotency: %{},
      guides: [],
      outbox: [],
      follows: OMap.new(),
      follow_mail: [],
      follow_mail_log: [],
      claim_states: [],
      # what a failed transaction puts back outside the db (see `EntityPurge`)
      undo: []
    }
  end

  def get(env, fun), do: Agent.get(env, fun, :infinity)
  def update(env, fun), do: Agent.update(env, fun, :infinity)
  def get_and_update(env, fun), do: Agent.get_and_update(env, fun, :infinity)

  @doc "The state of one network (areas, actors, db, vault…)."
  def net(%{handle: env, network_id: id}), do: get(env, & &1.networks[id])
  def db(scope), do: net(scope).db

  def update_net(%{handle: env, network_id: id}, fun),
    do: update(env, &update_in(&1, [:networks, id], fun))

  def get_and_update_net(%{handle: env, network_id: id}, fun) do
    get_and_update(env, fn s ->
      {reply, net} = fun.(s.networks[id])
      {reply, put_in(s, [:networks, id], net)}
    end)
  end

  def update_db(scope, fun), do: update_net(scope, &Map.update!(&1, :db, fun))

  def get_and_update_db(scope, fun) do
    get_and_update_net(scope, fn net ->
      {reply, db} = fun.(net.db)
      {reply, %{net | db: db}}
    end)
  end
end

defmodule Tejente.Knowledge.Test.InMemory.OMap do
  @moduledoc "A map that remembers insertion order (JavaScript `Map` semantics)."
  defstruct keys: [], map: %{}

  def new, do: %__MODULE__{}
  def get(%__MODULE__{map: m}, k), do: Map.get(m, k)
  def has?(%__MODULE__{map: m}, k), do: Map.has_key?(m, k)
  def size(%__MODULE__{map: m}), do: map_size(m)

  def put(%__MODULE__{keys: keys, map: m} = o, k, v) do
    if Map.has_key?(m, k),
      do: %{o | map: Map.put(m, k, v)},
      else: %{o | keys: keys ++ [k], map: Map.put(m, k, v)}
  end

  def delete(%__MODULE__{keys: keys, map: m} = o, k),
    do: %{o | keys: List.delete(keys, k), map: Map.delete(m, k)}

  def values(%__MODULE__{keys: keys, map: m}), do: Enum.map(keys, &Map.fetch!(m, &1))
  def entries(%__MODULE__{keys: keys, map: m}), do: Enum.map(keys, &{&1, Map.fetch!(m, &1)})
end

defmodule Tejente.Knowledge.Test.InMemory.Locks do
  @moduledoc "Area locks of one world: FIFO per key, held until released."
  use GenServer

  def start_link, do: GenServer.start_link(__MODULE__, :ok)
  def acquire(locks, key), do: GenServer.call(locks, {:acquire, key}, :infinity)
  def release(locks, key), do: GenServer.call(locks, {:release, key}, :infinity)

  @impl true
  def init(:ok), do: {:ok, %{held: MapSet.new(), waiting: %{}}}

  @impl true
  def handle_call({:acquire, key}, from, s) do
    if MapSet.member?(s.held, key),
      do:
        {:noreply, update_in(s, [:waiting, Access.key(key, :queue.new())], &:queue.in(from, &1))},
      else: {:reply, :ok, %{s | held: MapSet.put(s.held, key)}}
  end

  def handle_call({:release, key}, _from, s) do
    case :queue.out(Map.get(s.waiting, key, :queue.new())) do
      {{:value, next}, rest} ->
        GenServer.reply(next, :ok)
        {:reply, :ok, put_in(s, [:waiting, key], rest)}

      {:empty, _} ->
        {:reply, :ok, %{s | held: MapSet.delete(s.held, key)}}
    end
  end
end
