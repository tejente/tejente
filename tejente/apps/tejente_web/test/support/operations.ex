defmodule TejenteWeb.Test.Operations do
  @moduledoc """
  The operations whose queries are counted (PF6, `docs/PERFORMANCE.md`), apart from their numbers so another
  measurement can run the same ones on any network (SPRINT-156).

  A context is `%{session, question, evidence_question, claim_id}`: `session` the MCP session of who asks
  (`connect/2`, the same edge as a request), the two questions one a claim answers and one only documents do,
  and `claim_id` the claim to read. Every operation runs in the calling process, so its queries are told
  apart from any other's.
  """
  alias Tejente.Knowledge.Infrastructure.{PendingTrays, Scheduler}
  alias Tejente.Knowledge.Infrastructure.Scheduler.Round
  alias Tejente.Knowledge.Pending.Application.ApplyChanges
  alias Tejente.Knowledge.Search.Application.ListPending
  alias Tejente.Knowledge.Shared.Infrastructure.{EctoNetworkStatus, Repo}
  alias TejenteWeb.Composition
  alias TejenteWeb.Mcp.{Router, Tools}

  defmodule OnlyNetwork do
    @moduledoc false
    # the projection of the active networks, read as a tick reads it, keeping one of them
    def active_networks(scope) do
      only = Process.get(__MODULE__)

      scope
      |> EctoNetworkStatus.active_networks()
      |> Enum.filter(&(&1 == only))
    end
  end

  @doc "The session of the API key `token` in `network`, connected as a request connects it."
  def connect(network, token) do
    conn =
      :post
      |> Plug.Test.conn("/n/#{network}/mcp")
      |> Plug.Conn.put_req_header("authorization", "Bearer " <> token)
      |> Map.put(:path_params, %{"network" => network})
      |> TejenteWeb.ApiAuth.call([])

    {:ok, session} = Router.connect(Phantom.Session.new("operations"), conn)
    session
  end

  @doc "Calls the MCP tool `tool` with `args` in this process; its structured answer, or raises on an error."
  def call!(session, tool, args) do
    case apply(Tools, tool, [args, session]) do
      {:reply, %{isError: true} = error, _} ->
        raise "#{tool} #{inspect(args)}: #{inspect(error)}"

      {:reply, %{structuredContent: body}, _} ->
        body
    end
  end

  @doc """
  Every operation, in the order they are measured: `%{name, run}`, with `run.(context)` doing it, and:

  * `listed.(answer)`: how many of what it lists came back, to check the world has them;
  * `before.(context)`: what has to happen first and is not counted.

  The order matters: the tray is built after `pending` is read without one, and the idle round comes last.
  The row of the change needs `context.change`, a function that changes the network.
  """
  def all do
    reads() ++ pending_and_trays() ++ idle_round()
  end

  @doc """
  Runs once what has a first time (predicted gaps to save, phrasings to index, a tray to build), so that
  what is measured afterwards is the same every time.
  """
  def warm_up(context) do
    for %{run: run} <- reads(), do: run.(context)
    settle(context)
  end

  @doc "One tick of every scheduled process and one round of the trays: nothing is left waiting."
  def settle(context) do
    for process <- processes(), do: tick(context, process)
    tray_round(context)
  end

  @doc "The operations that read: those of the MCP tools and of the screens."
  def reads do
    [
      row(
        "search",
        tool(:search, &%{"question" => &1.question, "limit" => 50}),
        listed("results")
      ),
      row(
        "search answered by documents only",
        tool(:search, &%{"question" => &1.evidence_question, "limit" => 50}),
        listed("evidence")
      ),
      row("explore answerable", explore("answerable"), listed("items")),
      row("explore popular", explore("popular"), listed("items")),
      row("explore likely_gaps", explore("likely_gaps"), listed("items")),
      row(
        "explore for_me",
        explore("for_me", %{"context" => "wholesale settlement"}),
        listed("items")
      ),
      # `review_queue`, as `explore` serves it
      row("review_queue", explore("to_review", %{"limit" => 100}), listed("proposals")),
      row(
        "get_claim",
        tool(:get_claim, &%{"id" => &1.claim_id, "includeEvidence" => true}),
        listed("evidence")
      ),
      row("list_claims", list(:list_claims, %{}), listed("claims")),
      row("list_pending", &list_pending(&1, %{limit: 20}), listed(:items)),
      row("list_pending count_only", &list_pending(&1, %{count_only: true}), & &1.total),
      row("skill list", list(:skill, %{"action" => "list"}), listed("skills")),
      row("custody list", list(:custody, %{"action" => "list"}), listed("documents")),
      row("work search", list(:work, %{"action" => "search"}), listed("works")),
      row("workflow case-search", list(:workflow, %{"action" => "case-search"}), listed("cases")),
      row("pointer search", list(:pointer, %{"action" => "search"}), listed("pointers")),
      row("entity search", list(:entity, %{"action" => "search"}), listed("entities")),
      row("whoami", tool(:whoami, fn _ -> %{} end), &(&1["pending"]["total"] || 0)),
      row("configuration of one request", &load_config/1)
    ]
  end

  defp pending_and_trays do
    pending = list(:pending, %{})
    total = &(&1["totals"]["total"] || 0)

    [
      row("pending without a tray", pending, total, &drop_trays/1),
      row("pending from its tray", pending, total, &tray_round/1),
      row("tray round after a change", &tray_round/1, nil, & &1.change.())
    ]
  end

  # a network where nothing happens: what the listener of the trays, a poll of the network and one round of
  # the scheduled processes cost. The ticks of the round share the configuration, so it is apart from them.
  defp idle_round do
    [
      row("idle poll of the listener", fn _ -> poll() end, nil, &settle/1),
      row("idle poll of the trays", &poll_trays/1),
      row(
        "idle configuration of the ticks",
        &shared_deps/1,
        nil,
        &open_round/1
      )
    ] ++
      for process <- processes(), do: row("idle tick #{process}", &tick(&1, process))
  end

  defp row(name, run, listed \\ nil, before \\ nil),
    do: %{name: name, run: run, listed: listed, before: before}

  @doc "Forgets the trays of the network, so that `pending` is read from the tables."
  def drop_trays(context) do
    for table <- ~w(pending_items pending_trays) do
      Repo.query!("DELETE FROM knowledge.#{table} WHERE network_id = $1", [network(context)])
    end
  end

  @doc "One round of the trays of the network: builds those asked for and applies what changed."
  def tray_round(context) do
    {:ok, result} = ApplyChanges.run(Composition.scheduled_deps(network(context)))
    [] = result.failed
    result
  end

  @doc "What the process of the network does on every poll: with nothing waiting, it asks and goes."
  def poll_trays(context),
    do: :idle = PendingTrays.poll(network(context), &Composition.scheduled_deps/1)

  @doc """
  Opens a round of the scheduler that the ticks of the calling process over the network of the context share
  from now on, until the process ends. Its clock stands still, so that a slow machine loads nothing again.
  """
  def open_round(context) do
    {:ok, round} = Round.start_link(name: nil, clock: fn -> 0 end)
    caller = self()

    spawn_link(fn ->
      Round.during(round, fn ->
        send(caller, :round_open)
        Process.sleep(:infinity)
      end)
    end)

    receive do: (:round_open -> :ok)
    Process.put({Round, network(context)}, round)
  end

  defp shared_deps(context),
    do: Round.deps(round_of(context), network(context), &Composition.scheduled_deps/1)

  defp round_of(context), do: Process.get({Round, network(context)})

  @doc "What the listener asks on every poll: the active networks (once for the instance, not per network)."
  def poll,
    do: EctoNetworkStatus.active_networks(Tejente.Knowledge.Shared.Domain.Scope.new("_instance"))

  @doc "The names of the scheduled processes."
  def processes, do: Enum.sort(Scheduler.processes())

  @doc """
  One tick of the scheduled process `process` over the network of the context only, in the round of
  `open_round/1` when there is one.
  """
  def tick(context, process) do
    network = network(context)
    Process.put(OnlyNetwork, network)

    # the tasks of the tick read the projection from the process of the tick, this one
    %{status: :ran, networks: %{^network => {:ok, result}}} =
      Scheduler.tick(process,
        deps: &Composition.scheduled_deps/1,
        network_status: OnlyNetwork,
        round: round_of(context)
      )

    result
  end

  def network(%{session: %{assigns: %{network: network}}}), do: network

  defp load_config(context) do
    {:ok, _config, _status} = Composition.load_config(network(context))
  end

  defp list_pending(%{session: %{assigns: a}}, cmd) do
    {:ok, result} = ListPending.run(a.deps, a.member.id, cmd)
    result
  end

  defp tool(tool, args), do: fn context -> call!(context.session, tool, args.(context)) end

  # a list asked whole: 100 is the most of a page (PG1)
  defp list(tool, args), do: tool(tool, fn _ -> Map.put(args, "limit", 100) end)

  defp explore(mode, args \\ %{}),
    do: tool(:explore, fn _ -> Map.merge(%{"mode" => mode, "limit" => 20}, args) end)

  defp listed(key), do: &length(&1[key] || [])
end
