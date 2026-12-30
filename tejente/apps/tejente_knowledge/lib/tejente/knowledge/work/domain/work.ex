defmodule Tejente.Knowledge.Work.Domain.Work do
  @moduledoc """
  A piece of work (request 17, WK1–WK3): something somebody has to do, not something that is true. It
  lives in one area, has a title, a description and an acceptance criterion, a priority and an optional due
  date, people and agents assigned, links to what it is about, and a history of every change. Pure.

  States: `open ⇄ in_progress ⇄ blocked`, and it ends as `done`, `rejected` or `obsolete`, which are
  final. Blocking and closing need a reason. Reopening is a new work linked to the old one.

  Each assignee is `%{id, at, by}` and, optionally, `agent` (`%{id, name}`): the key of that person the work
  is for. A work is claimed by one key under a lease (`claim`, `lease_minutes`; WK19, ADR-079): a key is
  `%{id, name}`, and the web (`id: "web"`) is the person, who is never refused and claims nothing.

  The work of a phase of a case (ADR-081) also names it (`case_id`, `phase`, `visit`) and, when the phase is
  for a role, the `role`: born unassigned, a holder takes it and becomes its assignee (`via_role`), and going
  back to `open` gives it back to the role.

  A phase work with an `expected_time` (ISO 8601, ADR-082) is due that long after it is taken (`expected_at`,
  cleared by going back to `open`); `late_at` is the due instant already told, and stays.

  The work of a phase an external system does (ADR-143) names the `system` and nobody else: while it has no
  assignee the system has it; giving it to somebody takes it from the system for good.

  The case and timing fields are kept beside the stored work, not inside it (`detached_fields/0`).

  `links` are `%{type, id}` with type `:claim`, `:document`, `:gap` or `:work`. `history` entries are
  `%{at, by, kind, detail, reason}`.
  """
  alias Tejente.Knowledge.Shared.Domain.{DomainError, IsoDuration}

  @enforce_keys [:id, :area, :title, :author, :created_at]
  defstruct [
    :id,
    :area,
    :title,
    :description,
    :acceptance,
    :due_at,
    :author,
    :created_at,
    :updated_at,
    :closed_at,
    :result,
    :overdue_notified_at,
    :claim,
    :case_id,
    :phase,
    :visit,
    :role,
    :expected_time,
    :expected_at,
    :late_at,
    :system,
    lease_minutes: 60,
    priority: :normal,
    state: :open,
    assignees: [],
    links: [],
    history: []
  ]

  @type t :: %__MODULE__{}

  @priorities [:low, :normal, :high, :urgent]
  @standing [:open, :in_progress, :blocked]
  @closed [:done, :rejected, :obsolete]
  @moves %{open: [:in_progress], in_progress: [:open, :blocked], blocked: [:in_progress]}
  @link_types [:claim, :document, :gap, :work]
  @default_lease 60
  @lease_range 5..10_080
  @web "web"
  @assignment "Te han asignado un trabajo: "
  @free "Ya puedes empezar: "
  # who sends the notices of the network (SK32)
  @system "system"

  @detached [:case_id, :phase, :visit, :role, :expected_time, :expected_at, :late_at, :system]

  @doc "What a store keeps beside the work, so that a release that does not know it still loads the work."
  def detached_fields, do: @detached

  @doc "A text for matching: lowercase, no accents, no punctuation."
  def normalize_text(text) do
    text
    |> to_string()
    |> String.downcase()
    |> :unicode.characters_to_nfd_binary()
    |> String.replace(~r/\p{Mn}/u, "")
    |> String.replace(~r/[^[:alnum:]]+/u, " ")
  end

  @doc """
  Whether `phase` (nil for a work of no case) is the phase named `wanted`: the whole name, ignoring case and
  accents (WK23, PN27, ADR-088).
  """
  def same_phase?(nil, _wanted), do: false

  def same_phase?(phase, wanted) do
    name = String.trim(normalize_text(phase))
    name != "" and name == String.trim(normalize_text(wanted))
  end

  def default_lease, do: @default_lease
  def lease_range, do: @lease_range

  def priorities, do: @priorities
  def states, do: @standing ++ @closed
  def standing, do: @standing
  def closed, do: @closed
  def link_types, do: @link_types

  @doc "Whether `id` is who made a work, rather than the network itself (FM45)."
  def member?(id), do: id != @system

  @doc "A new work, `open`, with its first history entry."
  @spec create(map()) :: t()
  def create(attrs) do
    now = attrs.at

    # who made the assignment, which is whoever sends its handoff; the author unless a case advanced
    by = attrs[:by] || attrs.author

    %__MODULE__{
      id: attrs.id,
      area: attrs.area,
      title: attrs.title,
      description: attrs[:description],
      acceptance: attrs[:acceptance],
      priority: attrs[:priority] || :normal,
      due_at: attrs[:due_at],
      author: attrs.author,
      created_at: now,
      updated_at: now,
      lease_minutes: attrs[:lease_minutes] || @default_lease,
      assignees: Enum.map(attrs[:assignees] || [], &assignment(&1, attrs[:agent], by, now)),
      links: attrs[:links] || [],
      case_id: attrs[:case_id],
      phase: attrs[:phase],
      visit: attrs[:visit],
      role: attrs[:role],
      expected_time: attrs[:expected_time],
      system: attrs[:system],
      history:
        [entry(now, by, :created, %{priority: attrs[:priority] || :normal}, nil)] ++
          assigned_entry(attrs[:assignees] || [], attrs[:agent], by, now)
    }
  end

  defp assignment(id, nil, by, at), do: %{id: id, at: at, by: by}
  defp assignment(id, agent, by, at), do: %{id: id, at: at, by: by, agent: agent}

  defp assigned_entry([], _agent, _by, _at), do: []

  defp assigned_entry(ids, agent, by, at),
    do: [entry(at, by, :assigned, assigned_detail(ids, agent), nil)]

  defp assigned_detail(ids, nil), do: %{to: ids}
  defp assigned_detail(ids, agent), do: %{to: ids, agent: agent.name}

  @doc "The agent the assignment of `actor_id` names, or nil."
  @spec agent_of(t(), String.t()) :: map() | nil
  def agent_of(%__MODULE__{assignees: assignees}, actor_id),
    do: Enum.find_value(assignees, &(&1.id == actor_id && Map.get(&1, :agent)))

  # ── the handoff of an assignment (WK6) ───────────────────────────────────────────────────────

  @doc "How the text of the handoff that assigning sends begins."
  def assignment_opening, do: @assignment

  @doc "How the text of the notice that a work waits for nothing begins (WK35)."
  def free_opening, do: @free

  @doc """
  Whether `handoff` is the one sent to `to` for the assignment `%{by, at}` of the work `work_id`, and not
  another one the same sender wrote about it; or the notice of the network that the work is free, which counts
  as it (WK34).
  """
  def assignment?(handoff, work_id, to, %{by: by, at: at}) do
    match?(%{anchor: %{type: :work, id: ^work_id}, to: ^to}, handoff) and
      DateTime.compare(handoff.created_at, at) != :lt and
      (opens?(handoff, assigner(by), @assignment) or opens?(handoff, @system, @free))
  end

  # what an external system's answer assigned, the network sent (ADR-143)
  defp assigner("extsys_" <> _), do: @system
  defp assigner(by), do: by

  defp opens?(handoff, sender, opening),
    do: handoff.sender == sender and String.starts_with?(hd(handoff.messages).text, opening)

  @doc "`assignment?/4` for the handoff that a phase for a role sends, to the role (WF15)."
  def role_assignment?(handoff, %__MODULE__{role: role, id: id}) when is_binary(role) do
    # the notice that it is free goes to each of the others when one holder is left out (WK35)
    match?(%{anchor: %{type: :work, id: ^id}}, handoff) and
      ((handoff.to == role and String.starts_with?(hd(handoff.messages).text, @assignment)) or
         opens?(handoff, @system, @free))
  end

  def role_assignment?(_handoff, _work), do: false

  # ── role works (WF15) ──────────────────────────────────────────────────────────────────────

  @doc """
  Whether a holder of the role of the work may take it now with `key`: no other key holds it, and nobody has it
  or whoever took it let the lease lapse (or no longer offers the key that took it). The lease of another key
  counts also while the work is unassigned: whoever does not hold the role may have started it. A blocked or
  closed work is not taken.
  """
  def role_takeable?(%__MODULE__{role: nil}, _actor_id, _roles, _key, _now, _available), do: false

  def role_takeable?(%__MODULE__{} = work, actor_id, roles, key, now, available) do
    claim = live_claim(work, now, actor_id, available)

    work.role in roles and work.state in [:open, :in_progress] and
      not assignee?(work, actor_id) and
      free_for?(claim, key) and
      (work.assignees == [] or (not is_nil(work.claim) and is_nil(claim)))
  end

  defp free_for?(nil, _key), do: true
  defp free_for?(%{key_id: id}, %{id: id}), do: true
  defp free_for?(_claim, _key), do: false

  @doc "The holder becomes the assignee of a role work; whoever had taken it before stops being it."
  def take_role(%__MODULE__{} = work, actor_id, at) do
    kept = Enum.reject(work.assignees, &Map.get(&1, :via_role))
    taken = %{id: actor_id, at: at, by: actor_id, via_role: true}

    touch(
      %{keep_late(work, at) | assignees: kept ++ [taken], claim: nil, expected_at: due(work, at)},
      at,
      entry(at, actor_id, :assigned, %{to: [actor_id], role: work.role}, nil)
    )
  end

  # back to `open`, a role work is for its role again
  defp release_role(%__MODULE__{role: role} = work, :open) when is_binary(role),
    do: %{work | assignees: Enum.reject(work.assignees, &Map.get(&1, :via_role))}

  defp release_role(work, _to), do: work

  # ── the work of a phase when its case changes version (WF57, WF58) ──────────────────────────

  @doc """
  Whether nobody has taken it and it is still with whoever `responsible` of its phase names: `open`, with no
  claim, never assigned, unassigned or given to an agent by hand, and held by that person or that role.
  """
  @spec untouched?(t(), map()) :: boolean()
  def untouched?(%__MODULE__{state: :open, claim: nil} = work, responsible),
    do: not handled?(work) and held_by?(work, responsible)

  def untouched?(%__MODULE__{}, _responsible), do: false

  defp held_by?(%{role: nil, assignees: [], system: id}, %{system: id}) when is_binary(id),
    do: true

  defp held_by?(%{role: role, assignees: []}, %{role: role}) when is_binary(role), do: true

  defp held_by?(%{role: nil, assignees: [%{id: id} = assignment]}, responsible),
    do:
      not Map.has_key?(assignment, :agent) and
        id in [responsible[:person], responsible[:agent_of]]

  defp held_by?(_work, _responsible), do: false

  # an assignment made by hand since it was created, or since a change of version handed it over
  defp handled?(work) do
    Enum.any?(since_given(work), fn
      %{kind: :assigned, detail: detail} -> not Map.has_key?(detail, :role)
      %{kind: kind} -> kind in [:unassigned, :agent_assigned]
    end)
  end

  defp since_given(%{history: history} = work) do
    case history |> Enum.reverse() |> Enum.split_while(&(&1.kind != :handed_over)) do
      {_all, []} -> without_birth(work)
      {later, _earlier} -> later
    end
  end

  # a work born for a person has the assignment of its creation right after it; one born for a role, none
  defp without_birth(%{role: nil, history: [_created, %{kind: :assigned} | rest]}), do: rest
  defp without_birth(%{history: [_created | rest]}), do: rest

  @doc """
  The work of an open phase goes to another person or role, as the new version of its case names: its texts and
  times stay. `to` is `{:assignee, id}`, `{:role, role}` or `{:system, id}`.
  """
  @spec hand_over(t(), {:assignee | :role | :system, String.t()}, String.t(), DateTime.t()) :: t()
  def hand_over(%__MODULE__{} = work, to, by, at) do
    from =
      if work.assignees == [],
        do: [work.role || work.system],
        else: Enum.map(work.assignees, & &1.id)

    {assignees, role, system, named} =
      case to do
        {:assignee, id} -> {[assignment(id, nil, by, at)], nil, nil, id}
        {:role, role} -> {[], role, nil, role}
        {:system, id} -> {[], nil, id, id}
      end

    touch(
      %{work | assignees: assignees, role: role, system: system},
      at,
      entry(at, by, :handed_over, %{from: from, to: [named]}, nil)
    )
  end

  @doc "Notes in the history that a phase work was approved (WF16)."
  def approve(%__MODULE__{} = work, by, at),
    do: touch(work, at, entry(at, by, :approved, %{}, nil))

  # ── the claim (WK19–WK21) ──────────────────────────────────────────────────────────────────

  @doc "Whether the key is the person on the web."
  def web?(%{id: id}), do: id == @web

  @doc """
  The claim that still holds, or nil: not expired and not revoked. It is revoked when the key was offered as it
  took the work and the asking actor, whose claim it is, no longer offers it (`available`). A key that was never
  offered is not one that is no longer offered.
  """
  @spec live_claim(t(), DateTime.t(), String.t() | nil, [String.t()]) :: map() | nil
  def live_claim(%__MODULE__{claim: nil}, _now, _actor_id, _available), do: nil

  def live_claim(%__MODULE__{claim: claim}, now, actor_id, available) do
    revoked? = claim.offered and claim.actor_id == actor_id and claim.key_id not in available

    if not lapsed?(claim, now) and not revoked?, do: claim
  end

  @doc "Whether the lease of a claim is over."
  def lapsed?(%{expires_at: at}, now), do: DateTime.compare(at, now) != :gt

  @doc "The live claim of another key, which this one has to respect; nil for the holder and the web."
  def held_by_other(%__MODULE__{} = work, actor_id, key, now, available) do
    claim = live_claim(work, now, actor_id, available)
    if claim && not web?(key) && claim.key_id != key.id, do: claim
  end

  @doc """
  The agent the work is for, when this key may not start it; nil when it may. An agent no longer offered
  restricts nothing, as for a handoff (HO4). Who is not assigned may not start a work given to an agent:
  `available` says nothing of the agents of other people, so `offered` are the ids their owners offer (nil when
  the caller does not know, and then the agent restricts).
  """
  def reserved_for(%__MODULE__{} = work, actor_id, key, available, offered \\ nil) do
    cond do
      web?(key) -> nil
      assignee?(work, actor_id) -> other_agent(agent_of(work, actor_id), key, available)
      true -> others_agent(work, offered)
    end
  end

  defp other_agent(nil, _key, _available), do: nil

  defp other_agent(agent, key, available),
    do: if(agent.id != key.id and agent.id in available, do: agent)

  # the agent of another person's assignment
  defp others_agent(work, offered) do
    work.assignees
    |> Enum.map(&Map.get(&1, :agent))
    |> Enum.find(&(&1 && (is_nil(offered) or &1.id in offered)))
  end

  @doc "Whether this key may take the work now."
  def may_take?(%__MODULE__{} = work, actor_id, key, now, available),
    do:
      is_nil(held_by_other(work, actor_id, key, now, available)) and
        is_nil(reserved_for(work, actor_id, key, available))

  @doc """
  The key takes the work, or renews what it holds while the lease lasts; after it, taking it is a new claim.
  The claim records whether the key was offered (`available`) as it took it. The caller has checked
  `may_take?/5`. A new claim is written in the history, unless it takes it by moving it (`moved?`): the change of state says who and when.
  """
  @spec claim(t(), String.t(), map(), DateTime.t(), [String.t()], boolean()) :: t()
  def claim(%__MODULE__{} = work, actor_id, key, now, available, moved? \\ false) do
    cond do
      # a system holds no lease (ADR-143): a key that starts its work takes nothing
      web?(key) or is_binary(work.system) ->
        work

      holds?(work, key, now) ->
        renew(work, key, now)

      true ->
        expires_at = expiry(work, now)

        claim = %{
          actor_id: actor_id,
          key_id: key.id,
          key: key.name,
          offered: key.id in available,
          expires_at: expires_at
        }

        taken(%{work | claim: claim}, moved?, actor_id, now)
    end
  end

  defp taken(work, true, _actor_id, now), do: %{work | updated_at: now}

  defp taken(work, false, actor_id, now) do
    detail = %{key: work.claim.key, until: work.claim.expires_at}
    touch(work, now, entry(now, actor_id, :claimed, detail, nil))
  end

  @doc """
  Moves the expiry forward when this key is the holder and the lease still lasts. Leaves no trace: nothing of
  the work changed.
  """
  def renew(%__MODULE__{} = work, key, now) do
    if holds?(work, key, now),
      do: %{work | claim: %{work.claim | expires_at: expiry(work, now)}},
      else: work
  end

  defp holds?(%{claim: %{key_id: id} = claim}, %{id: id}, now), do: not lapsed?(claim, now)
  defp holds?(_work, _key, _now), do: false

  defp expiry(work, now), do: DateTime.add(now, work.lease_minutes * 60, :second)

  @spec open?(t()) :: boolean()
  def open?(%__MODULE__{state: state}), do: state in @standing

  @spec assignee?(t(), String.t()) :: boolean()
  def assignee?(%{assignees: assignees}, id), do: Enum.any?(assignees, &(&1.id == id))

  @doc "Moves to another standing state (`start`, `block`, back to `open`). Closing is `close/5`."
  @spec move(t(), atom(), String.t(), DateTime.t(), String.t() | nil) ::
          {:ok, t()} | {:error, DomainError.t()}
  def move(%__MODULE__{state: from} = work, to, by, at, reason) do
    cond do
      from in @closed ->
        {:error, DomainError.new(:invalid_transition, "Work #{work.id} is #{from}: it is final")}

      to not in Map.get(@moves, from, []) ->
        {:error, DomainError.new(:invalid_transition, ~s(Cannot go from "#{from}" to "#{to}"))}

      to == :blocked and blank?(reason) ->
        {:error, DomainError.new(:reason_required, "Blocking a work needs a reason")}

      true ->
        claim = if to == :in_progress, do: work.claim
        kept = if to == :open, do: keep_late(work, at), else: work
        moved = %{kept | state: to, claim: claim, expected_at: expected(work, to, at)}

        {:ok,
         touch(
           release_role(moved, to),
           at,
           entry(at, by, :state, %{from: from, to: to}, reason)
         )}
    end
  end

  @doc "Says in the history that the last change, a start, was made while it waited for another work (WK33)."
  def started_anyway(%__MODULE__{history: history} = work) do
    {rest, [last]} = Enum.split(history, -1)
    %{work | history: rest ++ [%{last | detail: Map.put(last.detail, :anyway, true)}]}
  end

  # ── the expected time (WF26–WF28) ──────────────────────────────────────────────────────────

  defp expected(_work, :open, _at), do: nil
  defp expected(%{expected_at: nil} = work, :in_progress, at), do: due(work, at)
  defp expected(work, _to, _at), do: work.expected_at

  # the delay stays when the take that was late ends before the sweep told it
  defp keep_late(work, at),
    do: if(passed?(work.expected_at, at), do: told_late(work), else: work)

  # counted from a take: nil without an expected time
  defp due(%{expected_time: nil}, _at), do: nil
  defp due(%{expected_time: time}, at), do: IsoDuration.add(at, IsoDuration.new!(time))

  @doc "Whether it is standing and past its expected time, or was already told so."
  @spec late?(t(), DateTime.t()) :: boolean()
  def late?(%__MODULE__{} = work, now),
    do: open?(work) and (not is_nil(work.late_at) or passed?(work.expected_at, now))

  @doc "Whether it was late, also once closed."
  @spec was_late?(t(), DateTime.t()) :: boolean()
  def was_late?(%__MODULE__{} = work, now),
    do: not is_nil(work.late_at) or passed?(work.expected_at, work.closed_at || now)

  @doc "Whether the sweep has to tell it: past the expected time of this take, and not told."
  @spec to_tell_late?(t(), DateTime.t()) :: boolean()
  def to_tell_late?(%__MODULE__{} = work, now),
    do:
      open?(work) and passed?(work.expected_at, now) and
        (is_nil(work.late_at) or DateTime.compare(work.late_at, work.expected_at) != :eq)

  @doc "Notes that it was told late."
  def told_late(%__MODULE__{} = work), do: %{work | late_at: work.expected_at}

  defp passed?(nil, _now), do: false
  defp passed?(at, now), do: DateTime.compare(at, now) != :gt

  @doc "Closes it as `done`, `rejected` or `obsolete`, always with a reason."
  @spec close(t(), atom(), String.t(), String.t(), DateTime.t(), map()) ::
          {:ok, t()} | {:error, DomainError.t()}
  def close(%__MODULE__{state: from} = work, outcome, reason, by, at, extra \\ %{}) do
    cond do
      from in @closed ->
        {:error, DomainError.new(:invalid_transition, "Work #{work.id} is already #{from}")}

      outcome not in @closed ->
        {:error, DomainError.new(:invalid_input, "outcome is done, rejected or obsolete")}

      blank?(reason) ->
        {:error, DomainError.new(:reason_required, "Closing a work needs a reason")}

      true ->
        result = Map.merge(%{outcome: outcome, reason: String.trim(reason)}, extra)

        {:ok,
         touch(
           %{work | state: outcome, closed_at: at, result: result, claim: nil},
           at,
           entry(at, by, :state, %{from: from, to: outcome}, reason)
         )}
    end
  end

  @doc "Whether it is open, past its due date and nobody was told yet (WK11)."
  @spec overdue?(t(), DateTime.t()) :: boolean()
  def overdue?(%__MODULE__{} = work, now),
    do:
      open?(work) and not is_nil(work.due_at) and is_nil(work.overdue_notified_at) and
        DateTime.compare(work.due_at, now) != :gt

  @doc "Notes that the assignees and the owner were told it is overdue."
  @spec notified_overdue(t(), DateTime.t()) :: t()
  def notified_overdue(%__MODULE__{} = work, at), do: %{work | overdue_notified_at: at}

  @doc "Adds assignees, each with `agent` if given; returns the work and who is new (nobody twice)."
  @spec assign(t(), [String.t()], String.t(), DateTime.t(), map() | nil) :: {t(), [String.t()]}
  def assign(%__MODULE__{} = work, ids, by, at, agent \\ nil) do
    added = ids |> Enum.uniq() |> Enum.reject(&assignee?(work, &1))

    if added == [] do
      {work, []}
    else
      new = Enum.map(added, &assignment(&1, agent, by, at))

      {touch(
         # given by hand it is the system's no more, also if it is left without assignee again
         %{work | assignees: work.assignees ++ new, system: nil},
         at,
         entry(at, by, :assigned, assigned_detail(added, agent), nil)
       ), added}
    end
  end

  @doc """
  Gives the assignment of `id` to another agent; `changed?` says whether it was another one. The assignment
  is dated again, since its handoff is sent again, and a claim of that person with another key is released.
  """
  @spec set_agent(t(), String.t(), map(), String.t(), DateTime.t()) :: {t(), boolean()}
  def set_agent(%__MODULE__{} = work, id, agent, by, at) do
    current = agent_of(work, id)

    if not assignee?(work, id) or (current && current.id == agent.id) do
      {work, false}
    else
      assignees =
        Enum.map(work.assignees, fn
          %{id: ^id} -> assignment(id, agent, by, at)
          other -> other
        end)

      claim =
        case work.claim do
          %{actor_id: ^id, key_id: key_id} when key_id != agent.id -> nil
          claim -> claim
        end

      {touch(
         %{work | assignees: assignees, claim: claim},
         at,
         entry(at, by, :agent_assigned, %{to: id, agent: agent.name}, nil)
       ), true}
    end
  end

  @doc "Removes assignees; the history says who had it."
  @spec unassign(t(), [String.t()], String.t(), DateTime.t()) :: {t(), [String.t()]}
  def unassign(%__MODULE__{} = work, ids, by, at) do
    removed = Enum.filter(Enum.uniq(ids), &assignee?(work, &1))

    if removed == [] do
      {work, []}
    else
      kept = Enum.reject(work.assignees, &(&1.id in removed))
      claim = if work.claim && work.claim.actor_id in removed, do: nil, else: work.claim

      {touch(
         %{work | assignees: kept, claim: claim},
         at,
         entry(at, by, :unassigned, %{from: removed}, nil)
       ), removed}
    end
  end

  @doc "Changes title, description, acceptance, priority, due date and lease; one history entry names what."
  @spec edit(t(), map(), String.t(), DateTime.t()) :: {t(), [atom()]}
  def edit(%__MODULE__{} = work, changes, by, at) do
    fields = [:title, :description, :acceptance, :priority, :due_at, :lease_minutes]

    changed =
      for f <- fields, Map.has_key?(changes, f), Map.get(work, f) != Map.get(changes, f), do: f

    if changed == [] do
      {work, []}
    else
      updated = Enum.reduce(changed, work, &Map.put(&2, &1, Map.fetch!(changes, &1)))
      # a new due date is a new chance to be late
      updated = if :due_at in changed, do: %{updated | overdue_notified_at: nil}, else: updated
      {touch(updated, at, entry(at, by, :edited, %{fields: changed}, nil)), changed}
    end
  end

  @doc "Adds and removes links (nobody twice)."
  @spec relink(t(), [map()], [map()], String.t(), DateTime.t()) :: {t(), boolean()}
  def relink(%__MODULE__{links: links} = work, add, remove, by, at) do
    updated = Enum.uniq((links -- remove) ++ add)

    if updated == links,
      do: {work, false},
      else:
        {touch(
           %{work | links: updated},
           at,
           entry(at, by, :linked, %{add: add, remove: remove}, nil)
         ), true}
  end

  defp touch(work, at, entry), do: %{work | updated_at: at, history: work.history ++ [entry]}

  defp entry(at, by, kind, detail, reason),
    do: %{at: at, by: by, kind: kind, detail: detail, reason: reason}

  defp blank?(text), do: String.trim(to_string(text || "")) == ""
end
