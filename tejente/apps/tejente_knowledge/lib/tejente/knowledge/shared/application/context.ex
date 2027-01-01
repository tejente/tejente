defmodule Tejente.Knowledge.Shared.Application.Context do
  @moduledoc """
  What a use case runs with: the deps, the actor, `emit/7` (append the event, route it to
  subscriptions and queue it for the workflow subscriptions and the external systems) and
  `notify/6` (enqueue a notice in the transaction of its effects, at most one per
  recipient and event, ADR-009/012).

  Business failures are raised as `DomainError` inside a use case, so the unit
  of work rolls back; `run/1` turns them into
  `{:error, error}` at the use case boundary.
  """
  alias Tejente.Knowledge.Shared.Application.{Deps, FollowQueue, NoticeQueue, Routing}
  alias Tejente.Knowledge.Shared.Domain.{AiStopped, DomainError, EffectiveLevel, Scope, Tx}

  @enforce_keys [:deps, :actor, :ref]
  defstruct [:deps, :actor, :ref]

  @type t :: %__MODULE__{deps: Deps.t(), actor: map(), ref: reference()}

  @graph_lock "_graph"

  @scheduler %{id: "system:scheduler", kind: :agent, roles: []}

  @doc "The actor of the background processes (ADR-010)."
  def scheduler, do: @scheduler

  @doc "The day of `at` as `YYYY-MM-DD`, or `fallback`."
  def day(nil, fallback), do: fallback
  def day(%DateTime{} = at, _fallback), do: at |> DateTime.to_date() |> Date.to_iso8601()

  @doc "Lock held by every write that reshapes `depends_on` edges between existing claims (ADR-017)."
  def graph_lock, do: @graph_lock

  @spec new(Deps.t(), map()) :: t()
  def new(%Deps{} = d, actor) do
    ref = make_ref()
    # notices sent by this use case, across lock retries
    Process.put({__MODULE__, ref}, MapSet.new())
    %__MODULE__{deps: d, actor: actor, ref: ref}
  end

  @doc "Runs a use case body: `{:ok, result}`, or `{:error, %DomainError{}}` for a business failure."
  @spec run((-> result)) :: {:ok, result} | {:error, DomainError.t()} when result: term()
  def run(fun) do
    {:ok, fun.()}
  rescue
    e in DomainError -> {:error, e}
  end

  @spec fail!(atom(), String.t(), map()) :: no_return()
  def fail!(code, message, details \\ %{}), do: raise(DomainError.new(code, message, details))

  @doc "Unwraps a domain result inside a use case, raising its error."
  def ok!({:ok, value}), do: value
  def ok!({:error, %DomainError{} = e}), do: raise(e)

  def now(%Deps{} = d), do: d.clock.now(d.scope)
  def next_id(%Deps{} = d, prefix), do: d.ids.next(d.scope, prefix)

  @doc """
  Writes need an active network (TN5): a suspended one allows reads only and a
  deleted one does not exist.
  """
  def writable!(%Deps{} = d) do
    case d.network_status.status(d.scope) do
      :active ->
        :ok

      :suspended ->
        fail!(:network_suspended, "Network #{d.scope.network_id} is suspended: reads only")

      status when status in [:deleted, :importing] ->
        network_not_found!(d)
    end
  end

  @doc """
  Writes into an area need the area not to be retiring (WB: area administration): while the network
  admin's retirement waits for the confirmation that the area is empty, nothing new may enter it.
  """
  def writable_area!(%Deps{}, %{status: :retiring} = area),
    do: fail!(:area_retiring, "Area #{area.id} is being retired: reads only")

  def writable_area!(%Deps{}, _area), do: :ok

  @doc "True while the network accepts writes."
  def writable?(%Deps{} = d), do: d.network_status.status(d.scope) == :active

  defp network_not_found!(d), do: fail!(:not_found, "Network #{d.scope.network_id} not found")

  @doc "The actor of the network; unknown actors are refused, and a deleted network does not exist."
  def resolve!(%Deps{} = d, actor_id) do
    if d.network_status.status(d.scope) in [:deleted, :importing], do: network_not_found!(d)

    case d.access.resolve(d.scope, actor_id) do
      {:ok, actor} -> actor
      {:error, :unknown_actor} -> fail!(:unknown_actor, "Unknown actor #{actor_id}")
    end
  end

  def resolve(%Deps{} = d, actor_id) do
    case d.access.resolve(d.scope, actor_id) do
      {:ok, actor} -> actor
      {:error, _} -> nil
    end
  end

  def can_see?(%Deps{} = d, actor, item), do: d.access.can_see?(d.scope, actor, item)

  @doc """
  Whether the actor is a member of an imported network who has not joined yet (ADR-158): nothing is sent to
  them, so that once they join they hear of what happens from then on.
  """
  @spec awaiting?(Deps.t(), String.t()) :: boolean()
  def awaiting?(%Deps{access: nil}, _actor_id), do: false
  def awaiting?(%Deps{} = d, actor_id), do: match?(%{awaiting: true}, resolve(d, actor_id))

  @spec notify(t(), Tx.t(), String.t(), map(), String.t(), String.t() | nil) :: :ok
  def notify(%__MODULE__{deps: d, ref: ref}, tx, recipient, event, summary, about \\ nil) do
    key = {recipient, event.id}
    sent = Process.get({__MODULE__, ref}, MapSet.new())

    if MapSet.member?(sent, key) or awaiting?(d, recipient) do
      :ok
    else
      Process.put({__MODULE__, ref}, MapSet.put(sent, key))

      d.outbox.enqueue(tx, %{
        id: next_id(d, "notice"),
        recipient: recipient,
        event: event,
        summary: summary,
        enqueued_at: now(d),
        about: about
      })
    end
  end

  @doc """
  Emits the event, routes it to matching subscriptions (ADR-012) and queues it for who follows its
  workflow (ADR-125) and for the external systems its case tells (ADR-142). `about` (`%{case: c, work: w}`) is what the caller has of them and may not be stored yet.
  """
  @spec emit(t(), Tx.t(), String.t(), String.t(), String.t() | nil, map(), map()) :: map()
  def emit(%__MODULE__{deps: d, actor: actor} = ctx, tx, type, stream, area, data, about \\ %{}) do
    event = %{
      id: next_id(d, "event"),
      type: type,
      at: now(d),
      actor: actor.id,
      area: area,
      stream: stream,
      data: Map.merge(provenance(d), data)
    }

    :ok = d.events.append(tx, [event])
    Routing.route_to_subscribers(ctx, tx, event)
    :ok = FollowQueue.enqueue(d, tx, event, about)
    :ok = NoticeQueue.enqueue(d, tx, event, about)
    event
  end

  @doc """
  How the actor came in (AC1), for the events and questions they leave: `%{via, via_id}` when an agent key
  or connection acts (its name and its id), `%{human: true}` when a person acts from a screen, and nothing
  for the system or when nobody is attributed. What was written before this existed carries none, so
  Activity can tell an old entry from a person's.
  """
  @spec provenance(Deps.t()) :: map()
  def provenance(%Deps{scope: scope}) do
    caller = Scope.caller(scope)

    cond do
      via = caller[:api_key_name] || caller[:api_key_id] ->
        %{via: via, via_id: caller[:api_key_id]} |> Map.reject(fn {_, v} -> is_nil(v) end)

      caller[:actor] not in [nil, "system"] ->
        %{human: true}

      true ->
        %{}
    end
  end

  @doc """
  `data` with `via`, the name of the agent key that is acting, when it is one (DQ2). It only tells a
  person from their agent in what waits for review; it decides nothing.
  """
  def with_via(%Deps{scope: scope}, data) do
    caller = Scope.caller(scope)

    case caller[:api_key_name] || caller[:api_key_id] do
      nil -> data
      via -> Map.put(data, :via, via)
    end
  end

  def must_claim(%Deps{} = d, id, reader \\ nil) do
    d.claims.get(reader || d.scope, id) || fail!(:not_found, "Claim #{id} not found")
  end

  def must_area(%Deps{} = d, id),
    do: d.areas.get(d.scope, id) || fail!(:area_not_found, "Area #{id} not found")

  @doc "Whether the actor reaches `needed` in the area (RP15): `:propose` or `:write`."
  def level?(%Deps{} = d, actor, area, needed),
    do: EffectiveLevel.includes?(d.access.level(d.scope, actor, area), needed)

  @doc """
  Refuses who does not reach `needed` in an area it sees: `propose` to send something for review, `write`
  to leave something there directly. Call it after the area was found visible.
  """
  def require_level!(%Deps{} = d, actor, area, needed) do
    if level?(d, actor, area, needed),
      do: :ok,
      else: fail!(:forbidden, below(actor, area, needed).message)
  end

  @doc "The violation of who does not reach `needed`, for the use cases that answer with a list of them."
  def below(actor, area, needed),
    do: %{code: :forbidden, message: "#{actor.id} needs the level #{needed} in area #{area}"}

  def authorize(%Deps{} = d, actor, area, action) do
    if d.access.can_decide?(d.scope, actor, area, action),
      do: :ok,
      else: fail!(:forbidden, "#{actor.id} cannot #{action} in area #{area}")
  end

  @doc "An area the actor cannot see does not exist for them (ADR-025)."
  def can_see_area?(%Deps{} = d, actor, id) do
    case d.areas.get(d.scope, id) do
      nil ->
        false

      area ->
        can_see?(d, actor, %{
          area: area.id,
          context: [],
          visibility: area.policy.default_visibility
        })
    end
  end

  @doc """
  The areas a retrieval of `actor` may rank, narrowed to `wanted` (nil = every area). `wanted` comes back
  untouched when the actor reads every area; otherwise only the ones they read, so what they cannot read
  takes no place in the ranking and changes no score (SPRINT-034). An empty list: nothing to retrieve.
  """
  def readable_areas(%Deps{} = d, actor, wanted \\ nil) do
    all = d.scope |> d.areas.tree(nil) |> Enum.map(& &1.id)
    seen = Enum.filter(all, &can_see_area?(d, actor, &1))

    cond do
      length(seen) == length(all) -> wanted
      wanted in [nil, []] -> seen
      true -> Enum.filter(wanted, &(&1 in seen))
    end
  end

  @doc """
  The areas the actor does not read, invisible or a door. What is in them is not even counted by the graph
  reads, and nothing is reached through it (ADR-071).
  """
  def unread_areas(%Deps{} = d, actor) do
    for a <- d.areas.tree(d.scope, nil), not can_see_area?(d, actor, a.id), do: a.id
  end

  @doc "The vector is computed by the caller BEFORE the transaction: no external calls while areas are locked."
  def index_claim(%Deps{} = d, tx, claim, vector) do
    meta = %{
      area: claim.area,
      kind: claim.kind,
      type: claim.type,
      claim_id: claim.id,
      origin: :text
    }

    :ok =
      d.vectors.upsert(
        tx,
        claim.id,
        vector,
        Map.merge(meta, %{model: d.embedder.model(d.scope), version: claim.version})
      )

    :ok = d.lexical.upsert(tx, claim.id, claim.text, meta)
  end

  def unindex_claim(%Deps{} = d, tx, id) do
    :ok = d.vectors.remove(tx, id)
    :ok = d.lexical.remove(tx, id)
  end

  def idempotency_key(use_case, request_id), do: "#{use_case}:#{request_id}"

  @doc "Embeds texts outside any transaction; a failing embedder is a business error."
  def embed!(%Deps{} = d, texts, input) do
    case d.embedder.embed(d.scope, texts, input) do
      {:ok, vectors} ->
        vectors

      {:error, reason} ->
        ai_stopped!(reason)
        fail!(:embedding_failed, "Embedding failed: #{inspect(reason)}")
    end
  end

  @doc "AIK10: raises the error of `reason`, what a model adapter answered, when it stops the AI of the network."
  @spec ai_stopped!(term()) :: :ok
  def ai_stopped!(reason) do
    if AiStopped.code?(reason), do: raise(AiStopped.error(reason)), else: :ok
  end

  @doc "Drops nil values: results omit the fields that have no value."
  def compact(map), do: map |> Enum.reject(fn {_k, v} -> is_nil(v) end) |> Map.new()
end
