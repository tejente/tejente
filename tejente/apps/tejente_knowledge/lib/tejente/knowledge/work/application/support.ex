defmodule Tejente.Knowledge.Work.Application.Support do
  @moduledoc false
  # What the use cases of work share (request 17): who sees a work and who may change it, the checks of
  # what a person writes, the links, and the shape a work is shown in.
  alias Tejente.Knowledge.Documents.Application.Source
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Work.Domain.{Work, WorkNote}

  @max_title 200
  @max_text 4000
  @max_criterion 2000
  @max_reason 1000
  @max_assignees 10
  @max_links 20

  def max_assignees, do: @max_assignees

  @doc "The work, if the actor sees its area; `not_found` for a missing one and a hidden one alike (WK5)."
  def visible!(%Deps{} = d, actor, id, reader) do
    # no id holds a NUL, and Postgres raises when asked for one
    with %Work{} = work <- id && not String.contains?(id, <<0>>) && d.work.get(reader, id),
         true <- Context.can_see_area?(d, actor, work.area) do
      work
    else
      _ -> Context.fail!(:not_found, "Work #{id} not found")
    end
  end

  @doc "Whether the area's owner. Owning an area is the right to approve in it."
  def owner?(%Deps{} = d, actor, area), do: d.access.can_decide?(d.scope, actor, area, "approve")

  @doc "The author, an assignee and the owner of the area may change a work (WK2)."
  def manager?(%Deps{} = d, actor, %Work{} = work),
    do: work.author == actor.id or Work.assignee?(work, actor.id) or owner?(d, actor, work.area)

  @doc "Only the author and the owner assign."
  def assigner?(%Deps{} = d, actor, %Work{} = work),
    do: work.author == actor.id or owner?(d, actor, work.area)

  def require_manager!(d, actor, work) do
    if manager?(d, actor, work),
      do: :ok,
      else: Context.fail!(:forbidden, "#{actor.id} cannot change work #{work.id}")
  end

  # ── what a person writes ─────────────────────────────────────────────────────────────────────

  def text!(value, field, max, required?) do
    text = String.trim(to_string(value || ""))

    cond do
      required? and text == "" ->
        Context.fail!(:invalid_input, "#{field} is required")

      String.length(text) > max ->
        Context.fail!(:invalid_input, "#{field} has at most #{max} characters")

      text == "" ->
        nil

      true ->
        text
    end
  end

  def title!(value), do: text!(value, "title", @max_title, true)
  def description!(value), do: text!(value, "description", @max_text, false)
  def acceptance!(value), do: text!(value, "acceptance", @max_criterion, false)

  # a column, not `jsonb`: Postgres takes no NUL there
  def note!(value),
    do:
      text!(String.replace(to_string(value || ""), <<0>>, ""), "note", WorkNote.max_text(), true)

  def reason!(value, required?) do
    if required? and String.trim(to_string(value || "")) == "",
      do: Context.fail!(:reason_required, "A reason is required"),
      else: text!(value, "reason", @max_reason, false)
  end

  def priority!(nil), do: :normal

  def priority!(value) do
    if value in Work.priorities(),
      do: value,
      else: Context.fail!(:invalid_input, "priority is #{Enum.join(Work.priorities(), ", ")}")
  end

  @doc "Refuses a text that carries what the area does not keep (WK12), saying which kind."
  def forbidden!(%Deps{} = d, area, texts, what \\ "work") do
    found =
      d.forbidden.detect(
        texts |> Enum.reject(&is_nil/1) |> Enum.join("\n"),
        area.policy.forbidden_data
      )

    if found != [] do
      [f | _] = found

      Context.fail!(
        :forbidden_data,
        ~s|Forbidden data (#{f.rule}): "#{f.match}". Area #{area.id} does not keep it: take it out of the #{what}|
      )
    end

    :ok
  end

  # ── assignees and links ─────────────────────────────────────────────────────────────────────

  @doc "The key that calls, from `opts`; without one it is the web."
  def key(opts) do
    name = Map.get(opts, :key, "web")
    %{name: name, id: Map.get(opts, :key_id, name)}
  end

  def available(opts), do: Map.get(opts, :available, [])

  @doc "The ids of the agents the assignees offer, when the edge says (nil otherwise)."
  def offered(opts), do: Map.get(opts, :offered)

  @doc "WK20: refuses when another key holds the work, naming who and until when."
  def free!(%Work{} = work, actor_id, key, now, available) do
    case Work.held_by_other(work, actor_id, key, now, available) do
      nil ->
        :ok

      claim ->
        Context.fail!(
          :work_claimed,
          "Work #{work.id} is held by agent #{claim.key} of #{claim.actor_id} until " <>
            "#{DateTime.to_iso8601(claim.expires_at)}"
        )
    end
  end

  @doc "WK20: refuses to start a work given to another agent."
  def not_reserved!(%Work{} = work, actor_id, key, available, offered) do
    case Work.reserved_for(work, actor_id, key, available, offered) do
      nil ->
        :ok

      agent ->
        Context.fail!(
          :work_reserved,
          "Work #{work.id} is assigned to agent #{agent.name}: only that agent or the person starts it"
        )
    end
  end

  @doc "A claim changes what keys may take: told to the prepared trays (PN20)."
  def claim_changed(%Deps{trays: nil}, _tx), do: :ok
  def claim_changed(%Deps{} = d, tx), do: d.trays.note(tx, "WorkClaimed")

  # ── the agent and the lease ─────────────────────────────────────────────────────────────────

  @doc "`agent` (`%{id, name}`, resolved by the edge) goes with exactly one assignee (WK17)."
  def agent!(nil, _assignees), do: nil

  def agent!(agent, assignees) do
    if length(assignees) != 1,
      do: Context.fail!(:invalid_input, "agent needs exactly one assignee in the same call")

    case agent do
      %{id: id, name: name} -> %{id: id, name: name}
      _ -> Context.fail!(:invalid_input, "agent is one the assignee offers")
    end
  end

  def lease!(nil), do: nil

  def lease!(minutes) do
    range = Work.lease_range()

    if is_integer(minutes) and minutes in range,
      do: minutes,
      else:
        Context.fail!(
          :invalid_input,
          "lease_minutes is a number from #{range.first} to #{range.last}"
        )
  end

  @doc "Assignees are members of the network (people or agents), at most 10."
  def assignees!(%Deps{} = d, ids) do
    ids = ids |> List.wrap() |> Enum.map(&to_string/1) |> Enum.uniq()

    if length(ids) > @max_assignees,
      do: Context.fail!(:invalid_input, "At most #{@max_assignees} people or agents per work")

    for id <- ids,
        is_nil(Context.resolve(d, id)),
        do: Context.fail!(:unknown_assignee, "#{id} is not a member of this network")

    ids
  end

  @doc "Links to what the actor sees, at most 20; the same answer for a missing and a hidden target."
  def links!(%Deps{} = d, actor, links) do
    links = links |> List.wrap() |> Enum.map(&normalize_link/1) |> Enum.uniq()

    if length(links) > @max_links,
      do: Context.fail!(:invalid_input, "At most #{@max_links} links per work")

    for link <- links,
        not link_visible?(d, actor, link),
        do: Context.fail!(:link_not_found, "#{link.type} #{link.id} not found")

    links
  end

  defp normalize_link(%{type: type, id: id}) when is_binary(id) and id != "" do
    type = if is_binary(type), do: String.to_existing_atom(type), else: type

    if type in Work.link_types(),
      do: %{type: type, id: id},
      else: Context.fail!(:invalid_input, "A link is a claim, a document, a gap or a work")
  rescue
    ArgumentError ->
      Context.fail!(:invalid_input, "A link is a claim, a document, a gap or a work")
  end

  defp normalize_link(_other), do: Context.fail!(:invalid_input, "A link has a type and an id")

  defp link_visible?(d, actor, %{type: :claim, id: id}) do
    case d.claims.get(d.scope, id) do
      nil -> false
      claim -> Context.can_see?(d, actor, claim)
    end
  end

  defp link_visible?(d, actor, %{type: :document, id: id}), do: Source.readable?(d, actor, id)

  defp link_visible?(d, actor, %{type: :gap, id: id}) do
    case d.gaps.get(d.scope, id) do
      nil -> false
      %{area: nil} -> true
      gap -> Context.can_see_area?(d, actor, gap.area)
    end
  end

  defp link_visible?(d, actor, %{type: :work, id: id}) do
    match?(%Work{}, d.work.get(d.scope, id)) and
      Context.can_see_area?(d, actor, d.work.get(d.scope, id).area)
  end

  # ── how a work is shown ─────────────────────────────────────────────────────────────────────

  @doc """
  What `works` name (the targets of their links and their external systems), read once for all of them, for
  `view/4` of each one of a list (PF36).
  """
  def named_by(%Deps{} = d, works) do
    ids = fn type ->
      for(w <- works, %{type: ^type, id: id} <- w.links, uniq: true, do: id)
    end

    by_id = &Map.new(&1, fn found -> {found.id, found} end)
    systems? = Enum.any?(works, & &1.system)

    %{
      claim: by_id.(d.claims.get_many(d.scope, ids.(:claim))),
      document: by_id.(d.documents.get_many(d.scope, ids.(:document))),
      gap: by_id.(d.gaps.get_many(d.scope, ids.(:gap))),
      work: by_id.(d.work.list_rows(d.scope, %{ids: ids.(:work)})),
      system: by_id.(if(systems?, do: d.external_systems.list(d.scope), else: []))
    }
  end

  @doc """
  A work as the reader may see it: the links to what they cannot see are left out, without a trace. `named`
  (`named_by/2`) holds what it names; without it, each thing is read on its own.
  """
  def view(%Deps{} = d, actor, %Work{} = work, opts \\ []) do
    named = opts[:named]

    base = %{
      id: work.id,
      area: work.area,
      title: work.title,
      description: work.description,
      acceptance: work.acceptance,
      state: work.state,
      priority: work.priority,
      due_at: work.due_at,
      author: work.author,
      assignees: Enum.map(work.assignees, & &1.id),
      assignee_agents: assignee_agents(work),
      lease_minutes: work.lease_minutes,
      claim: claim_view(d, work),
      links: Enum.filter(work.links, &shown_link?(d, actor, &1, named)),
      created_at: work.created_at,
      updated_at: work.updated_at,
      closed_at: work.closed_at,
      result: work.result
    }

    base =
      Map.merge(base, Context.compact(Map.take(work, Work.detached_fields())))
      |> named_system(d, named)

    if opts[:history], do: Map.put(base, :history, work.history), else: base
  end

  # XP2: the system that has the work, by its name
  defp named_system(%{system: id} = view, d, named) do
    system = if named, do: named.system[id], else: d.external_systems.get(d.scope, id)
    shown = %{id: id, name: (system && system.name) || id}

    shown =
      if system && system.waits_confirmation,
        do: Map.put(shown, :waits_confirmation, true),
        else: shown

    %{view | system: shown}
  end

  defp named_system(view, _d, _named), do: view

  defp shown_link?(d, actor, link, nil), do: link_visible?(d, actor, link)

  # `link_visible?/3` of a target that was already read
  defp shown_link?(d, actor, %{type: type, id: id}, named) do
    case {type, named[type][id]} do
      {_, nil} -> false
      {:claim, claim} -> Context.can_see?(d, actor, claim)
      {:document, document} -> Source.readable_document?(d, actor, document)
      {:gap, %{area: nil}} -> true
      {_gap_or_work, found} -> Context.can_see_area?(d, actor, found.area)
    end
  end

  defp assignee_agents(work) do
    for %{id: id, agent: agent} <- work.assignees, do: %{assignee: id, agent: agent}
  end

  # Only while the lease lasts: an expired one holds nothing.
  defp claim_view(d, work) do
    case Work.live_claim(work, Context.now(d), nil, []) do
      nil ->
        nil

      claim ->
        %{
          agent: claim.key,
          key_id: claim.key_id,
          by: claim.actor_id,
          expires_at: claim.expires_at
        }
    end
  end
end
