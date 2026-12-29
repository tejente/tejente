defmodule Tejente.Knowledge.History.Application.History do
  @moduledoc """
  history: how a claim, a handoff or an area changed over time (ADR-011). Read-only, except that reading the
  query log is itself recorded.

  `id` may be a handoff's, for its two sides only (HO2, HO15) and with the option `handoffs: true`, which the
  delivery edge gives to who holds `knowledge.handoff.read`; without it a handoff is not found. Area histories
  carry none.

  `cmd`: exactly one of `id` or `area`; `at` (state on that date), `from`,
  `until`, `include_queries` (audit permission only) and `open_source` (needs
  `id`: the source as stored at `at`, or now).

  Returns `{:ok, %{entries}}` plus `claim` (with `id` and `at`), `claims` (with
  `area` and `at`), `source` and `queries` when asked. Entries carry `at`,
  `type`, `actor`, `stream` and a readable `summary`, plus `agent` (the key name) when an agent
  proposed or disputed. With the option `detail: true` (the web, which writes them in its own
  language) each entry also carries the event `data`.
  """
  alias Tejente.Knowledge.Documents.Application.Source
  alias Tejente.Knowledge.Handoffs.Domain.Handoff
  alias Tejente.Knowledge.Shared.Application.{Context, Deps, VaultRead}
  alias Tejente.Knowledge.Shared.Domain.{DomainError, FileTypes, VaultReadError}

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, opts \\ %{}),
    do: Context.run(fn -> d |> history(actor_id, cmd, opts) |> detail(opts[:detail]) end)

  defp detail(result, true), do: result

  defp detail(result, _),
    do: Map.update!(result, :entries, fn entries -> Enum.map(entries, &Map.delete(&1, :data)) end)

  defp history(d, actor_id, cmd, opts) do
    validate(cmd)
    actor = Context.resolve!(d, actor_id)

    if cmd[:include_queries] && !d.access.can_audit?(d.scope, actor),
      do: Context.fail!(:forbidden, "Reading the query log needs audit permission")

    range = Context.compact(%{from: cmd[:from], until: cmd[:until] || cmd[:at]})
    # memo of visibility for this call only
    memo = make_ref()
    visible = &visible?(d, actor, memo, &1)

    result =
      cond do
        !cmd[:id] ->
          of_area(d, actor, cmd, range, visible)

        handoff = opts[:handoffs] == true && own_handoff(d, actor, cmd.id) ->
          of_handoff(d, handoff, range)

        true ->
          of_claim(d, actor, cmd, range, visible)
      end

    # Reading the query log leaves a trace of its own.
    if cmd[:include_queries], do: record_audit(d, actor, cmd)
    result
  end

  defp validate(cmd) do
    if !!cmd[:id] == !!cmd[:area],
      do: Context.fail!(:invalid_input, "Give exactly one of id or area")

    if cmd[:open_source] && !cmd[:id],
      do: Context.fail!(:invalid_input, "openSource needs id")
  end

  defp record_audit(d, actor, cmd) do
    :ok =
      d.usage.record(d.scope, %{
        at: Context.now(d),
        actor: actor.id,
        kind: :audit,
        question: "history of #{cmd[:id] || cmd[:area]}",
        areas: if(cmd[:area], do: [cmd.area]),
        answered: true,
        result_ids: if(cmd[:id], do: [cmd.id], else: [])
      })
  end

  defp visible?(d, actor, memo, id) do
    key = {__MODULE__, memo, id}

    case Process.get(key) do
      nil ->
        c = d.claims.get(d.scope, id)
        seen = !!c and Context.can_see?(d, actor, c)
        Process.put(key, seen)
        seen

      seen ->
        seen
    end
  end

  # Anybody else's and an expired one are not found, as a claim that does not exist.
  defp own_handoff(d, actor, id) do
    with %Handoff{} = handoff <- d.handoffs.get(d.scope, id),
         true <- Handoff.participant?(handoff, actor),
         false <- Handoff.expired?(handoff, Context.now(d)) do
      handoff
    else
      _ -> nil
    end
  end

  defp of_handoff(d, handoff, range) do
    stream = "handoff:#{handoff.id}"
    events = read(d, Map.put(range, :area, handoff.area))
    %{entries: for(e <- events, e.stream == stream, do: entry(e))}
  end

  defp of_claim(d, actor, cmd, range, visible) do
    claim = d.claims.get(d.scope, cmd.id)
    if !claim or !visible.(cmd.id), do: Context.fail!(:not_found, "Claim #{cmd.id} not found")
    events = read(d, Map.put(range, :area, claim.area))

    disputes =
      for e <- events,
          e.type == "DisputeOpened",
          data(e)[:claim] == cmd.id or data(e)[:against] == cmd.id,
          into: MapSet.new(),
          do: e.stream

    unread = unread(d, actor)

    entries =
      for e <- events,
          e.stream == "claim:#{cmd.id}" or MapSet.member?(disputes, e.stream),
          e = readable(d, e, unread),
          do: entry(e)

    at_claim = fn -> d.claims.get_at(d.scope, cmd.id, cmd.at) end

    %{entries: entries}
    |> put_if(cmd[:at], :claim, at_claim)
    |> put_if(cmd[:open_source], :source, fn ->
      open_source(d, actor, if(cmd[:at], do: at_claim.(), else: claim))
    end)
    |> put_if(cmd[:include_queries], :queries, fn ->
      d.usage.list(d.scope, Map.put(range, :claim, cmd.id))
    end)
  end

  defp put_if(map, condition, key, fun),
    do: if(condition, do: Map.put(map, key, fun.()), else: map)

  defp of_area(d, actor, cmd, range, visible) do
    area = Context.must_area(d, cmd.area)

    # An area the actor cannot see does not exist for them (ADR-025); the auditor audits every area.
    if not (Context.can_see_area?(d, actor, area.id) or d.access.can_audit?(d.scope, actor)),
      do: Context.fail!(:area_not_found, "Area #{area.id} not found")

    events = read(d, Map.put(range, :area, area.id))

    dispute_claim =
      for e <- events,
          e.type == "DisputeOpened",
          into: %{},
          do: {e.stream, to_string(data(e)[:claim])}

    unread = unread(d, actor)

    entries =
      for e <- events,
          shown?(e, dispute_claim, visible),
          e = readable(d, e, unread),
          do: entry(e)

    result = %{entries: entries}

    result =
      if cmd[:at],
        do:
          Map.put(
            result,
            :claims,
            Enum.filter(d.claims.list_at(d.scope, area.id, cmd.at), &visible.(&1.id))
          ),
        else: result

    if cmd[:include_queries],
      do: Map.put(result, :queries, d.usage.list(d.scope, Map.put(range, :area, area.id))),
      else: result
  end

  # The areas whose claims the history does not name; the auditor audits every area.
  defp unread(d, actor) do
    if d.access.can_audit?(d.scope, actor), do: [], else: Context.unread_areas(d, actor)
  end

  # An event names other claims. A link with one of an area the actor does not read is not in the history, as
  # it is not in `trace`; any other mention of one is told without its id (ADR-071).
  defp readable(_d, event, []), do: event

  defp readable(d, %{type: type} = event, unread)
       when type in ["LinkCreated", "LinkRepointed"] do
    ends = [data(event)[:from], data(event)[:to]]
    if Enum.any?(ends, &unread?(d, &1, unread)), do: nil, else: event
  end

  defp readable(d, event, unread) do
    hidden? = &unread?(d, &1, unread)
    data = Map.new(data(event), fn {key, value} -> {key, scrub(key, value, hidden?)} end)
    %{event | data: data}
  end

  # The ids of claims an event carries: alone, or as the root of a suspicion cause or of a list of them.
  defp scrub(:cause, %{root: root} = cause, hidden?), do: unless(hidden?.(root), do: cause)

  defp scrub(key, causes, hidden?) when key in [:causes, :removed] and is_list(causes),
    do: Enum.reject(causes, &hidden?.(&1.root))

  defp scrub(key, id, hidden?) when key in [:via, :into, :claim, :against],
    do: unless(hidden?.(id), do: id)

  defp scrub(_key, value, _hidden?), do: value

  defp unread?(d, "claim_" <> _ = id, unread) do
    case d.claims.get(d.scope, id) do
      nil -> false
      claim -> claim.area in unread
    end
  end

  defp unread?(_d, _id, _unread), do: false

  # What the area's history shows: events of the area itself (its rules changed) and those of claims the
  # actor can see.
  defp shown?(%{stream: "area:" <> _}, _dispute_claim, _visible), do: true

  defp shown?(e, dispute_claim, visible) do
    case claim_of(e, dispute_claim) do
      nil -> false
      claim_id -> visible.(claim_id)
    end
  end

  defp claim_of(%{stream: "claim:" <> id}, _dispute_claim), do: id
  defp claim_of(e, dispute_claim), do: Map.get(dispute_claim, e.stream)

  defp read(d, filter), do: d.events.read(d.scope, filter) |> Enum.to_list()

  defp open_source(_d, _actor, nil), do: nil

  defp open_source(d, actor, claim) do
    s = claim.source
    base = %{location: s.location, fingerprint: s[:excerpt_fingerprint], mode: s[:mode]}
    stored = if s[:vault_ref] && may_open?(d, actor, s), do: kept(d, s.vault_ref)

    if stored,
      do: Map.merge(base, copy(d, s, stored)),
      else: Map.put(base, :copy, false)
  end

  # a copy that cannot be read now is no copy to show; the rest of the history is
  defp kept(d, ref) do
    with nil <- d.vault.get(d.scope, ref) do
      VaultRead.missing(d.vault, d.scope, ref)
      nil
    end
  rescue
    error in VaultReadError ->
      VaultRead.failed(d.scope, error)
      nil
  end

  # Only a text file travels as content (EV14): of the others, where to download it.
  defp copy(d, source, stored) do
    media_type =
      FileTypes.resolve(d.reader.types(), stored.meta[:media_type], stored.meta[:name])

    if FileTypes.text?(media_type) and String.valid?(stored.content),
      do: %{copy: true, content: stored.content, media_type: media_type},
      else:
        Context.compact(%{
          copy: true,
          media_type: media_type,
          document_id: source[:document_id],
          note: "This file is not text: it is downloaded from custody"
        })
  end

  # A file in custody is opened only by who may download it (CU9).
  defp may_open?(d, actor, source),
    do: !source[:document_id] or Source.readable?(d, actor, source.document_id)

  defp data(e), do: e.data || %{}

  defp entry(e) do
    entry = %{
      at: e.at,
      type: e.type,
      actor: e.actor,
      stream: e.stream,
      summary: describe(e.type, data(e)),
      data: data(e)
    }

    # `via` of other events is the claim that caused them, not an agent.
    case e.type in ~w(ProposalCreated DisputeOpened) && data(e)[:via] do
      agent when is_binary(agent) -> Map.put(entry, :agent, agent)
      _ -> entry
    end
  end

  defp day(%DateTime{} = at), do: Context.day(at, "")
  defp day(other), do: to_string(other)

  # One readable line per event type; unknown types fall back to their name.
  defp describe("ProposalCreated", _x), do: "proposed"
  defp describe("ClaimPublished", _x), do: "published (active)"

  defp describe("VersionApproved", x),
    do: "new version approved#{if x[:version], do: " (v#{x.version})", else: ""}"

  defp describe("ClaimRejected", x), do: "rejected: #{x[:reason]}"
  defp describe("ClaimRenewed", x), do: "renewed until #{day(x[:valid_until])}"
  defp describe("ClaimArchived", x), do: "archived: #{x[:reason]}"
  defp describe("ClaimArchiveUndone", x), do: "archive undone: #{x[:reason]}"
  defp describe("ClaimRejectionUndone", x), do: "rejection undone: #{x[:reason]}"
  defp describe("ClaimsMerged", %{into: nil}), do: "merged into another claim"
  defp describe("ClaimsMerged", x), do: "merged into #{x[:into]}"
  defp describe("ClaimExpiryWarned", x), do: "owner warned: expires on #{day(x[:valid_until])}"
  defp describe("ClaimExpired", x), do: "expired (valid until #{day(x[:valid_until])})"

  defp describe("ClaimMarkedSuspect", %{cause: c}) when c != nil,
    do: "suspect: #{c.root} #{c.origin}"

  defp describe("ClaimMarkedSuspect", %{via: via}) when via != nil, do: "suspect via #{via}"
  defp describe("ClaimMarkedSuspect", _x), do: "suspect: something it depends on changed"
  defp describe("SuspicionCleared", x), do: "suspicion cleared, now #{x[:state]}"
  defp describe("HandoffSuperseded", x), do: "replaced by #{x[:superseded_by]}"
  defp describe("LinkCreated", x), do: "linked: #{x[:from]} #{x[:type]} #{x[:to]}"
  defp describe("LinkRepointed", x), do: "links moved from #{x[:from]} to #{x[:to]}"
  defp describe("SourceCaptured", _x), do: "source copied to the vault"
  defp describe("ImportFailed", x), do: "import failed (#{x[:reason]})"
  defp describe("DisputeOpened", x), do: "dispute opened (#{x[:type]})"
  defp describe("DisputeEvidenceAdded", x), do: "dispute evidence: #{x[:reason]}"

  defp describe("DisputeEscalated", x),
    do: "dispute escalated to #{x[:to]} (level #{x[:level]})"

  defp describe("DisputeResolved", x),
    do: "dispute #{x[:outcome]}#{if x[:reason], do: ": #{x.reason}", else: ""}"

  defp describe("AreaCreated", x), do: "area created by #{x[:by]}"

  defp describe("AreaPolicyChanged", x),
    do: "area rules changed by #{x[:by]} (they apply from now on)"

  defp describe("AreaRetired", x), do: "area retired by #{x[:by]}"

  defp describe(type, _x), do: type
end
