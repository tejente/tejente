defmodule Tejente.Knowledge.Infrastructure.Scheduler do
  @moduledoc """
  The periodic processes of the core (ADR-033, TN11): deliver notices, expire
  claims, escalate disputes, purge subscriptions, run imports, index the phrasings
  of the claims that are missing them (ADR-039), mark the late phases of cases
  (ADR-082), check the trays of `pending` (ADR-073), destroy the expired one-time secrets (ADR-103) and send
  the mails of the workflow subscriptions (ADR-125) and remove the data of old form spam (ADR-150).

  A tick takes the advisory lock of its process (one node at a time) with
  `pg_try_advisory_xact_lock` inside a transaction, so it needs no session
  state and works behind a `transaction` pooler. It then lists the active
  networks and runs the plain use case once per network, each in its own task:
  a crash in one network is reported and the others go on. A suspended or
  deleted network gets no run. The use cases stay as they are (re-runnable,
  each item re-checked in its own transaction); no logic here.

  The lock transaction writes nothing: the tasks use their own connections and
  commit on their own, so a failure of the tick rolls back none of their work.
  Besides the advisory lock it keeps the `AccessShareLock` taken when it reads
  the active networks, so DDL on that table waits for the tick to end. The
  advisory lock is released when the transaction ends (commit, error
  or a lost connection), and another node may then run the same process at any
  later moment, also just after this one: safe because the use cases are
  idempotent. Were the connection of the lock lost in the middle of a tick, a
  second node could run it at the same time, which the same re-checks cover.
  The transaction has no time limit (each task has its own) and turns off
  `idle_in_transaction_session_timeout`, as it is idle while the tasks work.

  `tick/2` is the whole behaviour and is called directly by tests; `Ticker`
  only calls it on a timer, when its turn comes (`Gate`: a tick needs a second
  connection while it holds the one of the lock, so they do not all work at
  once; TN14, ADR-127). Options: `:handle` (opaque scope handle),
  `:deps` (`network_id -> Deps`), `:network_status` (default the Ecto
  projection), `:networks_at_once` (default 2) and `:round`, the `Round` whose ticks share the deps of each
  network (PF13); without it each run builds its own.
  """
  alias Tejente.Knowledge.AccessRequests.Application.ExpireGrants, as: ExpireAccess
  alias Tejente.Knowledge.Cases.Application.SweepLate
  alias Tejente.Knowledge.Claims.Application.ExpireClaims
  alias Tejente.Knowledge.Disputes.Application.EscalateDisputes
  alias Tejente.Knowledge.Documents.Application.ExpireDocuments
  alias Tejente.Knowledge.ExternalSystems.Application.Deliver, as: ExternalNotices
  alias Tejente.Knowledge.Follows.Application.SendMails, as: WorkflowMails
  alias Tejente.Knowledge.Forms.Application.PurgeSpam, as: PurgeFormSpam
  alias Tejente.Knowledge.Handoffs.Application.ExpireHandoffs
  alias Tejente.Knowledge.Infrastructure.Scheduler.Round
  alias Tejente.Knowledge.Ingest.Application.RunImports
  alias Tejente.Knowledge.Pending.Application.Verify, as: VerifyTrays
  alias Tejente.Knowledge.Pointers.Application.Health, as: PointerHealth
  alias Tejente.Knowledge.Search.Application.IndexClaimAliases
  alias Tejente.Knowledge.Secrets.Application.ExpireSecrets
  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Shared.Infrastructure.{EctoNetworkStatus, Repo}
  alias Tejente.Knowledge.Skills.Application.Follow, as: SkillFollow
  alias Tejente.Knowledge.Subscriptions.Application.{DeliverNotices, PurgeSubscriptions}
  alias Tejente.Knowledge.Work.Application.{NotifyDependencies, NotifyOverdue}

  @processes %{
    deliver_notices: DeliverNotices,
    expire_claims: ExpireClaims,
    escalate_disputes: EscalateDisputes,
    purge_subscriptions: PurgeSubscriptions,
    run_imports: RunImports,
    index_claim_aliases: IndexClaimAliases,
    expire_documents: ExpireDocuments,
    expire_handoffs: ExpireHandoffs,
    work_overdue: NotifyOverdue,
    work_dependencies: NotifyDependencies,
    case_overdue: SweepLate,
    skill_follow: SkillFollow,
    pointer_health: PointerHealth,
    access_expiry: ExpireAccess,
    pending_verify: VerifyTrays,
    expire_secrets: ExpireSecrets,
    workflow_mails: WorkflowMails,
    external_notices: ExternalNotices,
    form_spam: PurgeFormSpam
  }
  @tasks Tejente.Knowledge.Infrastructure.Scheduler.Tasks
  @timeout 120_000

  @type result :: %{
          status: :ran | :locked,
          networks: %{String.t() => {:ok, term()} | {:error, term()}}
        }

  @doc "The process names."
  @spec processes() :: [atom()]
  def processes, do: Map.keys(@processes)

  @doc "The processes whose interval is above 0, with it."
  @spec enabled(keyword()) :: [{atom(), pos_integer()}]
  def enabled(config) do
    for {process, opts} <- config, (opts[:interval] || 0) > 0, do: {process, opts[:interval]}
  end

  @doc """
  How many processes work at once on this node, and on how many networks each, with a pool of `pool`
  connections (TN14, ADR-127). A tick uses one connection for its lock and one by network, so together they
  take at most three fifths of a pool of 5 or more. A pool of 1 cannot work: `Shared.PoolBudget` refuses it.
  """
  @spec limits(pos_integer()) :: %{slots: pos_integer(), networks_at_once: pos_integer()}
  def limits(pool),
    do: %{slots: max(div(pool, 5), 1), networks_at_once: if(pool < 3, do: 1, else: 2)}

  @doc "The advisory lock key of a process, the same on every node."
  @spec lock_key(atom()) :: integer()
  def lock_key(process), do: :erlang.phash2({"knowledge.scheduler", process}, 2_147_483_647)

  @doc "Runs one tick of `process` now."
  @spec tick(atom(), keyword()) :: result()
  def tick(process, opts) when is_map_key(@processes, process) do
    {:ok, result} =
      Repo.transaction(
        fn ->
          if try_lock?(process),
            do: %{status: :ran, networks: run_all(process, opts)},
            else: %{status: :locked, networks: %{}}
        end,
        timeout: :infinity
      )

    result
  end

  # Held until the transaction of the tick ends; there is nothing to unlock.
  defp try_lock?(process) do
    Repo.query!("SET LOCAL idle_in_transaction_session_timeout = 0")

    [[got]] =
      Repo.query!("SELECT pg_try_advisory_xact_lock($1::bigint)", [lock_key(process)]).rows

    got
  end

  defp run_all(process, opts) do
    status = Keyword.get(opts, :network_status, EctoNetworkStatus)
    networks = status.active_networks(Scope.new("_instance", opts[:handle]))

    round = opts[:round]
    deps = shared(round, opts[:deps])

    @tasks
    |> Task.Supervisor.async_stream_nolink(networks, &run_one(process, &1, deps),
      max_concurrency: Keyword.get(opts, :networks_at_once, 2),
      timeout: @timeout,
      on_timeout: :kill_task,
      ordered: true
    )
    |> Enum.zip(networks)
    |> Map.new(fn
      {{:ok, result}, network} -> {network, result}
      {{:exit, reason}, network} -> {network, {:error, {:crashed, reason}}}
    end)
    |> tap(&forget_changed(round, process, &1))
  end

  defp shared(nil, load), do: load
  defp shared(round, load), do: &Round.deps(round, &1, load)

  # What the round keeps of a network is dropped when the process may have changed its configuration
  # (`access_expiry` closes grants, which the configuration carries) and when its run did not end well.
  defp forget_changed(nil, _process, _results), do: :ok

  defp forget_changed(round, process, results) do
    for {network, result} <- results, changed?(process, result), do: Round.forget(round, network)
    :ok
  end

  defp changed?(:access_expiry, {:ok, %{expired: []}}), do: false
  defp changed?(:access_expiry, _result), do: true
  defp changed?(_process, {:error, _}), do: true
  defp changed?(_process, _result), do: false

  defp run_one(process, network, deps) do
    :telemetry.span([:knowledge, :scheduler, :run], %{process: process, network: network}, fn ->
      {Map.fetch!(@processes, process).run(deps.(network)), %{process: process, network: network}}
    end)
  end
end
