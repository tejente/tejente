defmodule Tejente.Knowledge.Test.InMemory.AreaRegistry do
  @moduledoc false
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.AreaRegistry
  alias Tejente.Knowledge.Test.InMemory.Env

  @impl true
  def get(scope, id), do: Map.get(Env.net(scope).areas, id)

  @impl true
  def tree(scope, root) do
    net = Env.net(scope)
    areas = Enum.map(net.area_ids, &Map.fetch!(net.areas, &1))
    if root, do: visit(areas, root), else: areas
  end

  defp visit(areas, id) do
    case Enum.find(areas, &(&1.id == id)) do
      nil -> []
      a -> [a | Enum.flat_map(Enum.filter(areas, &(&1.parent == id)), &visit(areas, &1.id))]
    end
  end
end

defmodule Tejente.Knowledge.Test.InMemory.AccessControl do
  @moduledoc """
  Who may see, decide and audit in a test world, as `ConfigAccessControl` answers it (CT3, ADR-047): the same
  calculation (`EffectiveLevel`) over a `NetworkConfig` made from the world: its areas and actors, what the
  network adds with `access:` (matrix cells, visibility set by hand, role catalog, key ceilings) and the access
  grants in force at the clock of the world, which are read from the `AccessStore`. A world with no `access:`
  has no matrix and no visibility levels: no area is a door.

  What differs from the Ecto side: the configuration is made at each call from the live state of the world,
  and the clock is the world's (the Ecto side compares with the system clock a delegation that ends).
  """
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.AccessControl
  alias Tejente.Knowledge.Shared.Domain.{EffectiveLevel, NetworkConfig}
  alias Tejente.Knowledge.Test.InMemory.{AccessStore, AreaRegistry, Clock, Env}

  @impl true
  def resolve(scope, id) do
    case Map.get(Env.net(scope).actors, id) do
      nil -> {:error, :unknown_actor}
      actor -> {:ok, actor}
    end
  end

  @impl true
  def actors(scope), do: Map.values(Env.net(scope).actors)

  @impl true
  def role?(scope, role) do
    net = Env.net(scope)

    role in Map.get(net.access, :role_catalog, []) or
      Enum.any?(net.actors, fn {_id, actor} -> role in actor.roles end) or
      Enum.any?(net.areas, fn {_id, area} -> role in [area.owner, area.steward] end)
  end

  @impl true
  def can_see?(scope, actor, item) do
    config = config(scope)

    case AreaRegistry.get(scope, item.area) do
      nil ->
        false

      area ->
        EffectiveLevel.owner?(actor, area) or EffectiveLevel.decider?(config, actor, area) or
          (EffectiveLevel.level(config, actor, area) != nil and item_allows?(actor, area, item))
    end
  end

  @impl true
  def can_decide?(scope, actor, area_id, action) do
    case AreaRegistry.get(scope, area_id) do
      nil ->
        false

      area ->
        # Agents never decide as owners: only through an explicit delegation.
        EffectiveLevel.owner?(actor, area) or EffectiveLevel.decider?(config(scope), actor, area) or
          delegated?(scope, actor, area, action)
    end
  end

  @impl true
  def level(scope, actor, area_id) do
    case AreaRegistry.get(scope, area_id) do
      nil -> nil
      area -> EffectiveLevel.level(config(scope), actor, area)
    end
  end

  @impl true
  def can_audit?(_scope, actor), do: "role:auditor" in actor.roles

  @impl true
  def door?(scope, actor, area_id) do
    case AreaRegistry.get(scope, area_id) do
      nil ->
        false

      area ->
        Map.get(config(scope).area_visibility, area.id) == :discoverable and
          not can_see?(scope, actor, %{
            area: area.id,
            context: [],
            visibility: area.policy.default_visibility
          })
    end
  end

  defp config(scope) do
    net = Env.net(scope)
    now = Clock.now(scope)

    grants =
      scope
      |> AccessStore.list_grants(%{states: [:active]})
      |> Enum.group_by(& &1.beneficiary)

    %NetworkConfig{
      areas: Enum.map(net.area_ids, &Map.fetch!(net.areas, &1)),
      actors: net.actors,
      role_cells: Map.get(net.access, :role_cells, %{}),
      area_visibility: Map.get(net.access, :area_visibility, %{}),
      closed_areas: Map.get(net.access, :closed_areas, []),
      role_catalog: Map.get(net.access, :role_catalog, []),
      key_ceilings: Map.get(net.access, :key_ceilings, %{}),
      grants: grants
    }
    |> NetworkConfig.current(now)
  end

  defp item_allows?(actor, area, item),
    do:
      item.visibility == area.policy.default_visibility or
        EffectiveLevel.allows?(actor, item.visibility)

  defp delegated?(scope, actor, area, action) do
    now = Clock.now(scope)

    Enum.any?(area.policy.delegations, fn d ->
      d.to == actor.id and action in d.actions and
        (d[:until] == nil or DateTime.compare(d.until, now) == :gt)
    end)
  end
end

defmodule Tejente.Knowledge.Test.InMemory.Clock do
  @moduledoc """
  Clock of the world: fixed, unless `tick/1` makes every reading a millisecond later than the one before,
  so that no two writes share an instant. What the stores date reads it too.
  """
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.Clock
  alias Tejente.Knowledge.Test.InMemory.Env

  @impl true
  def now(scope) do
    Env.get_and_update(scope.handle, fn
      # a clock that does not move answers what was set, to the digit
      %{tick: true} = env ->
        at = DateTime.add(env.clock, 1, :millisecond)
        {at, %{env | clock: at}}

      env ->
        {env.clock, env}
    end)
  end

  def tick(env), do: Env.update(env, &Map.put(&1, :tick, true))

  def advance_days(env, days),
    do: Env.update(env, &%{&1 | clock: DateTime.add(&1.clock, days * 86_400_000, :millisecond)})

  def set(env, at), do: Env.update(env, &%{&1 | clock: at})
end

defmodule Tejente.Knowledge.Test.InMemory.Ids do
  @moduledoc "Sequential ids, one counter for every prefix."
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.IdGenerator
  alias Tejente.Knowledge.Test.InMemory.Env

  @impl true
  def next(scope, prefix),
    do: Env.get_and_update(scope.handle, &{"#{prefix}_#{&1.ids + 1}", %{&1 | ids: &1.ids + 1}})
end

defmodule Tejente.Knowledge.Test.InMemory.HashingEmbedder do
  @moduledoc """
  Deterministic bag-of-words embedding: identical texts score 1.0.
  Same hash, buckets and normalisation as `Tejente.Knowledge.Shared.Infrastructure.HashingEmbedder`.
  """
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.Embedder
  alias Tejente.Knowledge.Test.InMemory.Env

  @impl true
  def model(scope), do: Env.get(scope.handle, & &1.embedder_model)

  @impl true
  def embed(_scope, texts, _input) do
    Tejente.Shared.ReadGroup.external!("the embedder")
    {:ok, Enum.map(texts, &vector/1)}
  end

  def vector(text) do
    counts =
      text
      |> String.downcase()
      |> then(&Regex.split(~r/[^\p{L}\p{N}]+/u, &1, trim: true))
      |> Enum.map(&bucket/1)
      |> Enum.frequencies()

    v = for i <- 0..63, do: Map.get(counts, i, 0) * 1.0
    norm = :math.sqrt(Enum.reduce(v, 0.0, &(&1 * &1 + &2)))
    norm = if norm == 0.0, do: 1.0, else: norm
    Enum.map(v, &(&1 / norm))
  end

  defp bucket(word) do
    word |> String.to_charlist() |> Enum.reduce(0, &rem(&2 * 31 + &1, 4_294_967_296)) |> rem(64)
  end
end

defmodule Tejente.Knowledge.Test.InMemory.Vault do
  @moduledoc false
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.Vault
  alias Tejente.Knowledge.Shared.Domain.TargetKind
  alias Tejente.Knowledge.Test.InMemory.Env

  @impl true
  def put(scope, content, meta) do
    Tejente.Shared.ReadGroup.external!("the vault")
    fp = TargetKind.fingerprint(content)
    ref = "vault_" <> String.slice(fp, 7, 64)

    Env.update_net(
      scope,
      &put_in(&1, [:vault, ref], %{content: content, meta: Map.put(meta, :fingerprint, fp)})
    )

    {:ok, %{ref: ref, fingerprint: fp}}
  end

  @impl true
  def put_stream(scope, source, meta, fingerprint) do
    content = source |> Enum.to_list() |> IO.iodata_to_binary()

    if TargetKind.fingerprint(content) == fingerprint,
      do: put(scope, content, meta),
      else: {:error, :hash_mismatch}
  end

  @impl true
  def get(scope, ref) do
    Tejente.Shared.ReadGroup.external!("the vault")
    Map.get(Env.net(scope).vault, ref)
  end

  @impl true
  def open(scope, ref) do
    case get(scope, ref) do
      nil ->
        nil

      %{content: content, meta: meta} ->
        %{stream: Stream.unfold(content, &chunk/1), size: byte_size(content), meta: meta}
    end
  end

  defp chunk(<<>>), do: nil
  defp chunk(rest) when byte_size(rest) <= 1_000, do: {rest, <<>>}
  defp chunk(rest), do: :erlang.split_binary(rest, 1_000)

  @impl true
  def exists?(scope, ref), do: Map.has_key?(Env.net(scope).vault, ref)

  @impl true
  def stage_open(scope, upload, number),
    do: {:ok, %{scope: scope, upload: upload, number: number, data: []}}

  @impl true
  def stage_write(handle, data), do: {:ok, %{handle | data: [handle.data, data]}}

  @impl true
  def stage_close(%{scope: scope, upload: upload, number: number, data: data}) do
    content = IO.iodata_to_binary(data)
    part = %{content: content, at: Tejente.Knowledge.Test.InMemory.Clock.now(scope)}
    Env.update_net(scope, &put_in(&1, [:stage, Access.key(upload, %{}), number], part))

    {:ok,
     %{
       size: byte_size(content),
       sha256: Base.encode16(:crypto.hash(:sha256, content), case: :lower)
     }}
  end

  @impl true
  def stage_abort(_handle), do: :ok

  @impl true
  def stage_parts(scope, upload),
    do:
      Env.net(scope).stage
      |> Map.get(upload, %{})
      |> Map.new(fn {n, p} -> {n, byte_size(p.content)} end)

  @impl true
  def stage_stream(scope, upload, number),
    do: [Env.net(scope).stage[upload][number].content]

  @impl true
  def stage_drop(scope, upload),
    do: Env.update_net(scope, &%{&1 | stage: Map.delete(&1.stage, upload)})

  @impl true
  def stage_sweep(scope, older_than) do
    old =
      for {upload, parts} <- Env.net(scope).stage,
          Enum.all?(parts, fn {_, p} -> DateTime.compare(p.at, older_than) == :lt end),
          do: upload

    for upload <- old, do: stage_drop(scope, upload)
    Enum.sort(old)
  end

  def staged(scope), do: Env.net(scope).stage

  @impl true
  def stage_bind(scope, upload, document_id),
    do: Env.update_net(scope, &put_in(&1, [:bound, upload], document_id))

  @impl true
  def stage_drop_document(scope, document_id) do
    for {upload, ^document_id} <- Env.net(scope).bound, do: stage_drop(scope, upload)
    :ok
  end

  @impl true
  def shred(scope, ref), do: Env.update_net(scope, &%{&1 | vault: Map.delete(&1.vault, ref)})

  @impl true
  def list_expired(_scope, _now), do: []

  @impl true
  def purge(scope), do: Env.update_net(scope, &%{&1 | vault: %{}})

  def files(scope), do: Env.net(scope).vault
end

defmodule Tejente.Knowledge.Test.InMemory.UploadClaims do
  @moduledoc "Claims in memory, on the clock of the test."
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.UploadClaims
  alias Tejente.Knowledge.Shared.Domain.Tx
  alias Tejente.Knowledge.Test.InMemory.{Clock, Env}

  @impl true
  def acquire(scope, upload, holder, seconds) do
    now = Clock.now(scope)

    case held(scope, upload) do
      {_, until} ->
        if DateTime.compare(until, now) == :gt,
          do: false,
          else: put(scope, upload, holder, now, seconds)

      nil ->
        put(scope, upload, holder, now, seconds)
    end
  end

  @impl true
  def renew(reader, upload, holder, seconds) do
    scope = Tx.scope(reader)

    case held(scope, upload) do
      {^holder, _} -> put(scope, upload, holder, Clock.now(scope), seconds)
      _ -> false
    end
  end

  @impl true
  def release(scope, upload, holder) do
    case held(scope, upload) do
      {^holder, _} ->
        Env.update_net(scope, &%{&1 | claims_held: Map.delete(&1.claims_held, upload)})

      _ ->
        :ok
    end

    :ok
  end

  def held(scope, upload), do: Env.net(scope).claims_held[upload]

  defp put(scope, upload, holder, now, seconds) do
    until = DateTime.add(now, ceil(seconds))
    Env.update_net(scope, &put_in(&1, [:claims_held, upload], {holder, until}))
    true
  end
end

defmodule Tejente.Knowledge.Test.InMemory.Notifier do
  @moduledoc "Records every digest; `fail/2` makes deliveries fail."
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.Notifier
  alias Tejente.Knowledge.Test.InMemory.Env

  @impl true
  def deliver(scope, recipient, notice) do
    Env.get_and_update(scope.handle, fn s ->
      if s.notifier_fails,
        do: {{:error, :unreachable}, s},
        else:
          {:ok,
           %{
             s
             | deliveries:
                 s.deliveries ++
                   [%{network: scope.network_id, recipient: recipient, notice: notice}]
           }}
    end)
  end

  def fail(env, fails?), do: Env.update(env, &%{&1 | notifier_fails: fails?})
  def deliveries(env), do: Env.get(env, & &1.deliveries)
  def to(env, recipient), do: env |> deliveries() |> Enum.filter(&(&1.recipient == recipient))
end

defmodule Tejente.Knowledge.Test.InMemory.UsageLog do
  @moduledoc "Outside the transactional state on purpose: usage is never rolled back."
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.UsageLog
  alias Tejente.Knowledge.Test.InMemory.Env

  # A record made inside a transaction stays here when it fails; the table rolls it back, though callers
  # record outside transactions. An activity position is the place in the log of the network, not the
  # sequence of the instance.
  @impl true
  def record(scope, entry), do: Env.update_net(scope, &%{&1 | usage: &1.usage ++ [entry]})

  @impl true
  def list(scope, f) do
    scope
    |> entries()
    |> Enum.filter(fn e ->
      (!f[:area] or f[:area] in (e[:areas] || [])) and (!f[:claim] or f[:claim] in e.result_ids) and
        (!f[:from] or DateTime.compare(e.at, f[:from]) != :lt) and
        (!f[:until] or DateTime.compare(e.at, f[:until]) != :gt)
    end)
    |> Enum.map(&without_vector(&1, f[:vector]))
  end

  defp without_vector(entry, false), do: Map.delete(entry, :vector)
  defp without_vector(entry, _), do: entry

  @impl true
  def activity(scope, %{from: from, limit: limit} = f) do
    scope
    |> entries()
    |> Enum.with_index(1)
    |> Enum.filter(fn {e, _seq} ->
      DateTime.compare(e.at, from) != :lt and (!f[:actor] or e[:actor] == f.actor) and
        (f[:agent_made] != true or not Map.has_key?(e, :human))
    end)
    |> Enum.reverse()
    |> Enum.take(limit)
    |> Enum.map(fn {e, seq} -> %{seq: seq, entry: Map.drop(e, [:vector, :candidates])} end)
  end

  @impl true
  def answer_counts(scope, since) do
    scope
    |> entries()
    |> Enum.filter(
      &(&1[:answered] && &1[:kind] != :audit && DateTime.compare(&1.at, since) != :lt)
    )
    |> Enum.flat_map(& &1.result_ids)
    |> Enum.frequencies()
  end

  @impl true
  def answerers(scope, since) do
    scope
    |> entries()
    |> Enum.filter(
      &(&1[:answered] && &1[:kind] != :audit &&
          (is_nil(since) or DateTime.compare(&1.at, since) != :lt))
    )
    |> Enum.flat_map(fn e -> Enum.map(Map.get(e, :answered_by, []), &{&1, e[:actor]}) end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.map(fn {claim, people} -> {claim, people |> Enum.uniq() |> Enum.take(2)} end)
  end

  def entries(scope), do: Env.net(scope).usage
end

defmodule Tejente.Knowledge.Test.InMemory.AiUsage do
  @moduledoc "What the model calls of a world cost; a test seeds it with `record/2`."
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.AiUsage
  alias Tejente.Knowledge.Test.InMemory.Env

  # The check constraints of the table. A key a test seeds nothing for is accepted, though the column
  # is not null: `ListActivityTest` seeds calls with neither status nor cost source.
  @checks [
    kind: {"ai_usage_log_kind", ~w(chat embedding decision)},
    cost_source: {"ai_usage_log_cost_source", ~w(provider none)},
    status: {"ai_usage_log_status", ~w(ok error)}
  ]

  # As the usage log, a record inside a failed transaction stays here.
  # A call of no network (the instance's own) is only read by the instance report, which is not a
  # callback: there is no world to put it in, so it is dropped.
  @impl true
  def record(nil, entry), do: check!(entry)

  def record(scope, entry) do
    :ok = check!(entry)
    # the column is numeric(18,10)
    entry = Map.update!(entry, :cost, &Decimal.round(&1, 10))
    Env.update_net(scope, &%{&1 | ai_usage: &1.ai_usage ++ [entry]})
    if entry[:ai_credit], do: add_to_month(scope, entry)
    :ok
  end

  # the counter is of the instance: in the world, not in a network
  defp add_to_month(scope, %{at: at, cost: cost}) do
    Env.update(scope.handle, fn world ->
      Map.update(world, :ai_credit_months, %{month(at) => cost}, fn months ->
        Map.update(months, month(at), cost, &Decimal.add(&1, cost))
      end)
    end)
  end

  defp month(at), do: at |> DateTime.to_date() |> Date.beginning_of_month()

  @impl true
  def credit_spent(scope, since), do: scope |> Env.net() |> spent_since(since)

  @impl true
  def credits_spent(%{handle: handle}, sinces) do
    networks = Env.get(handle, & &1.networks)
    Map.new(sinces, fn {network, since} -> {network, spent_since(networks[network], since)} end)
  end

  # a network with no call has none, also one the store never saw
  defp spent_since(nil, _since), do: Decimal.new(0)

  defp spent_since(net, since) do
    net
    |> Map.fetch!(:ai_usage)
    |> Enum.filter(&(&1[:ai_credit] == true and DateTime.compare(&1.at, since) != :lt))
    |> sum()
  end

  @impl true
  def month_spent(scope, month) do
    Env.get(scope.handle, fn world ->
      world |> Map.get(:ai_credit_months, %{}) |> Map.get(month, Decimal.new(0))
    end)
  end

  defp check!(entry) do
    for {key, {constraint, allowed}} <- @checks,
        Map.has_key?(entry, key) and entry[key] not in allowed,
        do: raise("#{constraint}: #{inspect(entry[key])} is not one of #{inspect(allowed)}")

    :ok
  end

  @impl true
  def total(scope, %{from: from, to: to} = f) do
    scope
    |> Env.net()
    |> Map.fetch!(:ai_usage)
    |> Enum.filter(fn e ->
      DateTime.compare(e.at, from) != :lt and DateTime.compare(e.at, to) != :gt and
        (!f[:actor_id] or e[:actor_id] == f.actor_id)
    end)
    |> sum()
  end

  @impl true
  def cost_of(scope, column, ids) do
    scope
    |> Env.net()
    |> Map.fetch!(:ai_usage)
    |> Enum.filter(&(&1[column] in ids))
    |> Enum.group_by(& &1[column])
    |> Map.new(fn {id, rows} -> {id, sum(rows)} end)
  end

  defp sum(rows), do: rows |> Enum.map(& &1.cost) |> Enum.reduce(Decimal.new(0), &Decimal.add/2)
end

defmodule Tejente.Knowledge.Test.InMemory.QuestionCache do
  @moduledoc false
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.QuestionCache
  alias Tejente.Knowledge.Test.InMemory.Env

  @impl true
  def get(scope, claim, version), do: Map.get(Env.net(scope).questions, "#{claim}@#{version}")

  @impl true
  def get_many(scope, wanted) do
    for {claim, version} <- wanted,
        cached = get(scope, claim, version),
        cached not in [nil, []],
        into: %{},
        do: {{claim, version}, cached}
  end

  @impl true
  def save(scope, claim, version, questions),
    do: Env.update_net(scope, &put_in(&1, [:questions, "#{claim}@#{version}"], questions))

  def entries(scope), do: Env.net(scope).questions
end

defmodule Tejente.Knowledge.Test.InMemory.AnswerVerdicts do
  @moduledoc false
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.AnswerVerdicts
  alias Tejente.Knowledge.Test.InMemory.Env

  @impl true
  def get(scope, question_hash, claim, version, model),
    do: Map.get(Env.net(scope).verdicts, {question_hash, claim, version, model})

  @impl true
  def save(scope, question_hash, claim, version, model, verdict),
    do:
      Env.update_net(
        scope,
        &put_in(
          &1,
          [:verdicts, {question_hash, claim, version, model}],
          # the columns are floats
          %{score: verdict.score / 1, confidence: verdict.confidence / 1}
        )
      )
end

defmodule Tejente.Knowledge.Test.InMemory.ScriptedLlm do
  @moduledoc """
  Test double for the language model (ADR-013): answers come
  from a handler set by each test, which may raise to simulate errors or timeouts.
  """
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.StructuredLlm
  alias Tejente.Knowledge.Test.InMemory.Env

  @impl true
  def generate(scope, req) do
    Tejente.Shared.ReadGroup.external!("the model")

    handler =
      Env.get_and_update(
        scope.handle,
        &{&1.llm.handler,
         &1
         |> update_in([:llm, :calls], fn c -> c ++ [req] end)
         |> update_in([:llm, :scopes], fn c -> c ++ [scope] end)}
      )

    try do
      {:ok, handler.(req)}
    rescue
      e -> {:error, Exception.message(e)}
    end
  end

  def respond(env, handler), do: Env.update(env, &put_in(&1, [:llm, :handler], handler))
  def calls(env), do: Env.get(env, & &1.llm.calls)
  def scopes(env), do: Env.get(env, & &1.llm.scopes)
end

defmodule Tejente.Knowledge.Test.InMemory.ScriptedJudge do
  @moduledoc """
  Test double for the answer judge (GP7–GP10): a handler set by each test decides, per
  `(question, claim)`, the verdict or an error; every call is recorded. By default nothing answers.
  """
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.AnswerJudge
  alias Tejente.Knowledge.Test.InMemory.Env

  @impl true
  def judge(scope, question, claim) do
    Tejente.Shared.ReadGroup.external!("the judge")

    handler =
      Env.get_and_update(
        scope.handle,
        &{&1.judge.handler,
         update_in(&1, [:judge, :calls], fn c ->
           c ++
             [
               %{
                 question: question,
                 claim: claim.id,
                 area: Tejente.Knowledge.Shared.Domain.Scope.caller(scope)[:area]
               }
             ]
         end)}
      )

    try do
      handler.(question, claim)
    rescue
      e -> {:error, Exception.message(e)}
    end
  end

  def respond(env, handler), do: Env.update(env, &put_in(&1, [:judge, :handler], handler))
  def calls(env), do: Env.get(env, & &1.judge.calls)

  @doc "A verdict of the double: `answers?` with a probability and a confidence."
  def verdict(answers?, score, opts \\ []) do
    {:ok,
     %{
       answers?: answers?,
       score: score,
       confidence: opts[:confidence] || score,
       model: opts[:model] || "in-memory-judge",
       cached?: false
     }}
  end
end

defmodule Tejente.Knowledge.Test.InMemory.PlainTextReader do
  @moduledoc "Plain text and markdown: a line starting with \"# \" opens a section."
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.DocumentReader

  @impl true
  def types, do: [{"text/plain", ".txt"}, {"text/markdown", ".md"}]

  @impl true
  def check(_content, _media_type), do: :ok

  @impl true
  def read(content, media_type) do
    if String.starts_with?(media_type, "text/"),
      do: {:ok, sections(content)},
      else: {:error, "Unsupported media type #{media_type}"}
  end

  defp sections(content) do
    {done, current} =
      content
      |> String.split("\n")
      |> Enum.reduce({[], %{title: nil, lines: []}}, fn
        "# " <> title, {done, current} ->
          {flush(done, current), %{title: String.trim(title), lines: []}}

        line, {done, current} ->
          {done, %{current | lines: current.lines ++ [line]}}
      end)

    flush(done, current)
  end

  defp flush(done, current) do
    case current.lines |> Enum.join("\n") |> String.trim() do
      "" ->
        done

      text ->
        done ++ [if(current.title, do: %{title: current.title, text: text}, else: %{text: text})]
    end
  end
end

defmodule Tejente.Knowledge.Test.InMemory.PagedReader do
  @moduledoc """
  A reader that gives pages, standing for the PDF one: a form feed ends a page, a first line
  starting with \"# \" titles it, and a blank page gives no section but keeps its number.
  """
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.DocumentReader

  @impl true
  def types, do: [{"text/plain", ".txt"}, {"text/markdown", ".md"}]

  @impl true
  def check(_content, _media_type), do: :ok

  @impl true
  def read(content, _media_type) do
    sections =
      for {page, number} <- content |> String.split("\f") |> Enum.with_index(1),
          String.trim(page) != "",
          do: section(String.trim(page), number)

    {:ok, sections}
  end

  defp section("# " <> page, number) do
    [title, text] = String.split(page, "\n", parts: 2)
    %{title: title, page: number, text: String.trim(text)}
  end

  defp section(text, number), do: %{page: number, text: text}
end

defmodule Tejente.Knowledge.Test.InMemory.Fetcher do
  @moduledoc "Serves documents registered by the test."
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.SourceFetcher
  alias Tejente.Knowledge.Test.InMemory.Env

  @impl true
  def fetch(scope, location) do
    Tejente.Shared.ReadGroup.external!("the fetcher")

    case Env.get(scope.handle, &Map.get(&1.fetcher, location)) do
      nil -> {:unreachable, "not found"}
      doc -> {:ok, doc}
    end
  end

  def register(env, location, content, media_type),
    do:
      Env.update(
        env,
        &put_in(&1, [:fetcher, location], %{content: content, media_type: media_type})
      )
end

defmodule Tejente.Knowledge.Test.InMemory.PatternDetector do
  @moduledoc "Forbidden data by pattern."
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.ForbiddenDataDetector

  @patterns %{
    "email" => ~r/[A-Za-z0-9_.+-]+@[A-Za-z0-9_-]+\.[A-Za-z0-9_.]+/,
    "phone" => ~r/\+?[0-9][0-9 ]{8,}[0-9]/,
    "national_id" => ~r/\b[0-9]{8}[A-Z]\b/
  }

  @impl true
  def detect(text, rules) do
    Enum.flat_map(rules, fn rule ->
      pattern = Map.get_lazy(@patterns, rule, fn -> Regex.compile!(rule) end)
      pattern |> Regex.scan(text) |> Enum.map(fn [m | _] -> %{rule: rule, match: m} end)
    end)
  end
end

defmodule Tejente.Knowledge.Test.InMemory.NetworkStatus do
  @moduledoc """
  The networks projection of the world: one status per network (default `:active`). The networks of a world
  count as recorded from the start, as `Boot` records every network; the table lists as active only those it
  has a row for.
  """
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.NetworkStatus
  alias Tejente.Knowledge.Test.InMemory.Env

  @statuses [:active, :suspended, :deleted]

  @impl true
  def status(scope) do
    case Env.net(scope) do
      nil -> :active
      net -> net.status
    end
  end

  @impl true
  def indexing(_scope), do: nil

  # A network the world does not hold gets an empty one, as the table takes a row for any id.
  @impl true
  def record(scope, status) do
    if status not in @statuses,
      do: raise("network_status_check: #{inspect(status)} is not a status of a network")

    if is_nil(Env.net(scope)),
      do: Env.add_network(scope.handle, scope.network_id, %{areas: [], actors: []})

    Env.update_net(scope, &%{&1 | status: status})
  end

  # sorted by bytes here, by the database collation in the table: the same for generated ids
  @impl true
  def active_networks(scope) do
    Env.get(scope.handle, fn s ->
      for {id, %{status: :active}} <- s.networks, do: id
    end)
    |> Enum.sort()
  end
end

defmodule Tejente.Knowledge.Test.InMemory.NetworkData do
  @moduledoc """
  Empties what a network stores: everything a tenant table holds but its status. The areas and actors of the
  world stay (they are configuration), and so does the vault, which is not of Knowledge.
  """
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.NetworkData
  alias Tejente.Knowledge.Test.InMemory.Env

  @impl true
  def purge(scope) do
    Env.update_net(scope, fn net ->
      %{
        net
        | db: Env.empty_db(),
          usage: [],
          ai_usage: [],
          questions: %{},
          verdicts: %{},
          trays: %{},
          tray_items: %{},
          # the queue of the trays counts over the events, which start again
          applied: 0,
          dropped: MapSet.new(),
          notes: []
      }
    end)
  end

  @impl true
  def any?(scope), do: Env.net(scope).db != Env.empty_db()
end

defmodule Tejente.Knowledge.Test.InMemory.SynonymEmbedder do
  @moduledoc """
  `HashingEmbedder` that knows that "stock" and "existencias" are the same word: what a real embedding model
  does with synonyms and a lexical one does not (SPRINT-027).
  """
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.Embedder

  alias Tejente.Knowledge.Test.InMemory.HashingEmbedder

  @impl true
  def model(scope), do: HashingEmbedder.model(scope)

  @impl true
  def embed(scope, texts, input),
    do: HashingEmbedder.embed(scope, Enum.map(texts, &synonyms/1), input)

  defp synonyms(text), do: String.replace(text, ~r/stock/iu, "existencias")
end

defmodule Tejente.Knowledge.Test.InMemory.StorageLedger do
  @moduledoc "The bytes of the files in memory, on the clock of the test. `limit/2` gives the network a limit."
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.StorageLedger
  alias Tejente.Knowledge.Shared.Domain.Tx
  alias Tejente.Knowledge.Test.InMemory.{Clock, Env}

  def limit(scope, bytes), do: Env.update_net(scope, &%{&1 | storage_limit: bytes})

  @impl true
  def limit(scope), do: Env.net(scope).storage_limit

  @impl true
  def used(scope, except, part_seconds) do
    entries = Env.net(scope).storage
    alive = DateTime.add(Clock.now(scope), -part_seconds)
    made = for {_, e} <- entries, not e.part?, e.upload, do: e.upload

    for {key, e} <- entries,
        key != except[:key],
        not e.part? or
          (e.upload != except[:upload] and e.upload not in made and
             DateTime.after?(e.at, alive)),
        reduce: 0,
        do: (sum -> sum + e.bytes)
  end

  @impl true
  def reserve(scope, entry, limit, part_seconds) do
    before = Env.net(scope).storage[entry.key]
    except = %{key: entry.key, upload: if(entry.part?, do: nil, else: entry.upload)}

    if used(scope, except, part_seconds) + entry.bytes <= limit or
         (before && entry.bytes <= before.bytes) do
      now = Clock.now(scope)
      kept = (before && before.kept) || false

      update(scope, &put_entry(&1, entry, now, kept))
    else
      :full
    end
  end

  defp put_entry(entries, entry, now, kept) do
    entries
    |> Map.new(fn {key, e} -> {key, touched(e, entry, now)} end)
    |> Map.put(entry.key, Map.merge(entry, %{at: now, kept: kept}))
  end

  # a new part keeps the room of the earlier ones of its upload
  defp touched(%{part?: true, upload: upload} = e, %{part?: true, upload: upload}, now),
    do: %{e | at: now}

  defp touched(e, _entry, _now), do: e

  @impl true
  def keep(scope, %{bytes: nil, key: key}),
    do: update(scope, &Map.update!(&1, key, fn e -> %{e | kept: true} end))

  def keep(scope, entry) do
    kept = Map.merge(entry, %{at: Clock.now(scope), kept: true})
    update(scope, &Map.put(&1, entry.key, kept))
  end

  @impl true
  def release(scope, key) do
    update(scope, fn entries ->
      if match?(%{^key => %{kept: false}}, entries), do: Map.delete(entries, key), else: entries
    end)
  end

  @impl true
  def pending(scope, seconds) do
    limit = DateTime.add(Clock.now(scope), -seconds)

    for {key, %{part?: false, kept: false, at: at}} <- Env.net(scope).storage,
        not DateTime.after?(at, limit),
        do: key
  end

  @impl true
  def forget(reader, key), do: update(Tx.scope(reader), &Map.delete(&1, key))

  @impl true
  def forget_upload(reader, upload) do
    update(Tx.scope(reader), fn entries ->
      Map.reject(entries, fn {_, e} -> e.part? and e.upload == upload end)
    end)
  end

  defp update(scope, fun) do
    Env.update_net(scope, &%{&1 | storage: fun.(&1.storage)})
    :ok
  end
end

defmodule Tejente.Knowledge.Test.InMemory.FollowMailer do
  @moduledoc "Records the mails of the workflow subscriptions; `fail/2`, `status/3` and `on_send/2` steer it."
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.FollowMailer
  alias Tejente.Knowledge.Test.InMemory.Env

  def sent(env), do: Env.get(env, & &1.follow_mail.sent)
  def fail(env, recipients), do: put(env, :failing, recipients)
  # every mail that carries an item for which `fun` is true is refused
  def fail_items(env, fun), do: put(env, :failing_item, fun)
  def status(env, who, status), do: Env.update(env, &put_in(&1.follow_mail.status[who], status))
  def on_send(env, fun), do: put(env, :on_send, fun)

  defp put(env, key, value), do: Env.update(env, &put_in(&1.follow_mail[key], value))

  @impl true
  def current(scope), do: {:ok, scope}

  @impl true
  def status(%{handle: env}, who),
    do: Env.get(env, &Map.get(&1.follow_mail.status, who, :ok))

  @impl true
  def deliver(%{handle: env, network_id: network}, recipient, items, %{over_limit: over?}) do
    mail = Env.get(env, & &1.follow_mail)
    if mail.on_send, do: mail.on_send.()

    cond do
      # as the web adapter: with no mail configured, or no address, nothing is tried
      Map.get(mail.status, recipient, :ok) != :ok ->
        :unavailable

      recipient in mail.failing or
          (mail.failing_item && Enum.any?(items, mail.failing_item)) ->
        {:error, :mail_failed}

      true ->
        sent = %{network: network, recipient: recipient, items: items, over_limit: over?}
        Env.update(env, &update_in(&1.follow_mail.sent, fn all -> all ++ [sent] end))
    end
  end
end

defmodule Tejente.Knowledge.Test.InMemory.ReadGroup do
  @moduledoc "The read group in memory: it shares nothing, and marks the group for the guard of PF40."
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.ReadGroup

  @impl true
  def run(_scope, fun), do: Tejente.Shared.ReadGroup.mark(fun)
end
