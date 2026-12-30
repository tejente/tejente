defmodule Tejente.Knowledge.ExternalSystems.Application.Notice do
  @moduledoc """
  The body of a notice (XN6-XN8, ADR-142), composed when it is sent from the case as it is then.

  What goes is decided by the areas the SYSTEM is allowed, never by a person's view nor by the rights of the
  system actor. Nothing here asks the access control about an actor: each thing is taken only when its own
  area is one of those, and what is left out leaves no trace, no count and no mark. A claim also needs to be
  read by whoever reads its area; a document must never have been shared with certain people. Secrets and
  handoffs never go, nor e-mail addresses but those a form was sent with (FM51).

  A case a form opened carries the submission it came with, whole and marked as data from outside (FM51),
  read when the notice is composed: a deleted one leaves nothing.
  """
  alias Tejente.Knowledge.Cases.Domain.{Case, Flow}
  alias Tejente.Knowledge.Claims.Domain.Claim
  alias Tejente.Knowledge.ExternalSystems.Application.PhaseWork
  alias Tejente.Knowledge.ExternalSystems.Domain.{Delivery, Endpoint, NoticeBody, PhaseCode}
  alias Tejente.Knowledge.ExternalSystems.Domain.NoticeBody.Submitted
  alias Tejente.Knowledge.Forms.Application.{Beside, Support}
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}

  @version 1
  @max_notes 200
  # not a gap the network only predicted, nor one somebody dismissed
  @gap_states [:open, :proposed, :resolved]

  @doc "`{:ok, body}`, or `:dropped` when the case is gone or its area is not allowed any more."
  @spec compose(Deps.t(), Delivery.t(), Endpoint.t()) :: {:ok, binary()} | :dropped
  def compose(%Deps{} = d, %Delivery{} = delivery, %Endpoint{} = endpoint) do
    case d.cases.get(d.scope, delivery.case_id) do
      %Case{} = c ->
        view = %{d: d, areas: endpoint.areas, names: d.notice_edge.names(d.scope)}

        if area(view, c.area), do: {:ok, body(view, delivery, c)}, else: :dropped

      nil ->
        :dropped
    end
  end

  # the area when the system is allowed it and it exists
  defp area(_view, nil), do: nil

  defp area(%{d: d, areas: areas}, id),
    do: if(Endpoint.within?([id], areas), do: d.areas.get(d.scope, id))

  defp body(view, delivery, c) do
    case_works = works(view, c)
    {notes, cut?} = latest_notes(view, case_works)

    NoticeBody.encode(
      notice(Map.put(view, :notes, notes), delivery, c, case_works),
      cut?,
      actions(view.d, delivery, c)
    )
  end

  # ── the links of a phase (ADR-143) ──────────────────────────────────────────

  # only the notice of a phase, and only while the work is still that system's
  defp actions(d, delivery, c) do
    with true <- Delivery.phase?(delivery) and is_nil(delivery.code_ended_at),
         work = d.work.get(d.scope, delivery.work_id),
         true <- PhaseWork.held?(delivery, work, c) do
      %{actions: links(d, delivery, c, work)}
    else
      _ -> %{}
    end
  end

  defp links(d, delivery, c, work) do
    version = d.workflows.get_version(d.scope, c.version_id)
    phase = Flow.find(version.phases, work.phase)
    base = d.notice_edge.base_url(d.scope)
    link = &%{method: "PUT", url: base <> "/external/phase/" <> &1}
    mac = d.phase_signer.mac(PhaseCode.material(d.scope.network_id, delivery))

    answers =
      case Flow.answers(phase) do
        [] -> %{}
        branches -> %{branches: branches}
      end

    close =
      if phase.requires_approval, do: %{}, else: %{close: Map.merge(link.("close"), answers)}

    Map.merge(
      %{
        work_id: work.id,
        code: PhaseCode.encode(d.scope.network_id, delivery.id, mac),
        expires_at: time(PhaseCode.expires_at(delivery, Context.now(d))),
        approval_required: phase.requires_approval,
        note: link.("note"),
        block: link.("block")
      },
      close
    )
  end

  # work id => its latest notes, and whether any work has more than a notice carries
  defp latest_notes(view, works) do
    pages =
      Map.new(works.all, fn {id, _} ->
        {id, view.d.work_notes.page(view.d.scope, id, nil, @max_notes + 1)}
      end)

    {Map.new(pages, fn {id, page} -> {id, Enum.take(page, @max_notes)} end),
     Enum.any?(pages, fn {_, page} -> length(page) > @max_notes end)}
  end

  defp notice(view, delivery, c, case_works) do
    d = view.d

    %{
      version: @version,
      type: "notice",
      id: delivery.id,
      sequence: delivery.number,
      event: event(view, delivery, c, case_works),
      network: d.notice_edge.network(d.scope),
      case: case_view(view, c, case_works)
    }
  end

  defp event(view, delivery, c, works) do
    event =
      view.d.events.read(view.d.scope, %{stream: delivery.stream})
      |> Enum.find(&(&1.id == delivery.event_id)) ||
        %{at: delivery.queued_at, actor: nil, data: %{}}

    {phase, reason} = said(delivery, event.data, c, works)

    Context.compact(%{
      name: delivery.event,
      time: time(event.at),
      by: name(view, event.actor),
      phase: phase,
      reason: reason
    })
  end

  # the phase and the reason: what an event of a work says goes only with the work
  defp said(%{stream: "work:" <> id}, data, _c, works) do
    case works.all[id] do
      nil -> {nil, nil}
      work -> {work.phase, data[:reason]}
    end
  end

  defp said(%{event: "case.cancelled"}, data, c, _works),
    do: {data[:phase], data[:reason] || c.reason}

  defp said(_delivery, data, _c, _works), do: {data[:phase], data[:reason]}

  # the works of the phases and those hanging from the case, of the allowed areas only
  defp works(view, c) do
    steps = for %{work_id: id} <- c.steps, is_binary(id), do: id
    hanging = for %{type: :work, id: id} <- c.attachments, id not in steps, do: id

    all =
      (steps ++ hanging)
      |> get_many(view.d, view.d.work)
      |> Map.filter(fn {_, work} -> area(view, work.area) end)

    %{all: all, hanging: Enum.filter(hanging, &is_map_key(all, &1)), steps: steps}
  end

  defp case_view(view, c, works) do
    d = view.d
    version = d.workflows.get_version(d.scope, c.version_id)
    shown = shown(view, c, works)
    view = Map.put(view, :phases, (version && version.phases) || [])

    Context.compact(%{
      id: c.id,
      name: c.name,
      state: c.state,
      phase: c.phase,
      link: d.notice_edge.case_link(d.scope, c.id),
      workflow: %{name: version && version.name, version: c.version},
      reason: c.reason,
      stalled:
        c.stalled &&
          %{phase: c.stalled.phase, reason: named(view, c.stalled.reason), at: time(c.stalled.at)},
      history: history(view, c, works, shown),
      phases: Enum.map(c.steps, &step(view, &1, works, shown)),
      entities: shown.entities,
      claims: shown.claims,
      pointers: shown.pointers,
      gaps: shown.gaps,
      works: Enum.map(works.hanging, &work(view, works.all[&1], shown)),
      documents: shown.documents,
      submission: submission(view, c)
    })
  end

  # the whole submission, only while the system is allowed its area and it still has its data
  defp submission(%{d: d} = view, c) do
    with %{data: %{}} = sent <- d.forms.submission_of_case(d.scope, c.id),
         %{} <- area(view, sent.area) do
      version = d.forms.get_version(d.scope, sent.form_id, sent.version)

      %{
        origin_note: Support.origin_note(sent),
        id: sent.id,
        form_id: sent.form_id,
        submitted_at: time(sent.submitted_at),
        notice: Support.outside_notice(),
        data: submitted(version, sent)
      }
    else
      _ -> nil
    end
  end

  # only here is a value marked as sent, so that it keeps its e-mail addresses (FM51, XN7)
  defp submitted(version, sent) do
    for field <- Beside.values(version, sent, Enum.map(version.fields, & &1.key)),
        do: %{field | value: %Submitted{value: field.value}}
  end

  # what hangs from the case and from its works, and what of it the system may be told
  defp shown(view, c, works) do
    attached = Enum.group_by(c.attachments, & &1.type, & &1.id)
    listed = Enum.filter(Enum.uniq(works.steps ++ works.hanging), &is_map_key(works.all, &1))
    result_claims = result_claims(works, listed)
    linked = Enum.flat_map(listed, &view.d.entities.entities_of(view.d.scope, :work, &1))
    visible = visible(view, c, works, result_claims, linked)

    pick = fn type, ids, shape ->
      ids |> Enum.uniq() |> Enum.flat_map(&List.wrap(visible[type][&1])) |> Enum.map(shape)
    end

    %{
      visible: visible,
      entities:
        ((attached[:entity] || []) ++ linked)
        |> Enum.flat_map(&List.wrap(visible.entity[&1]))
        |> Enum.uniq_by(& &1.id)
        |> Enum.map(&entity/1),
      claims: pick.(:claim, (attached[:claim] || []) ++ result_claims, &claim/1),
      pointers: pick.(:pointer, attached[:pointer] || [], &pointer/1),
      gaps: pick.(:gap, attached[:gap] || [], &gap/1),
      documents: pick.(:document, attached[:document] || [], &document/1)
    }
  end

  defp result_claims(works, listed) do
    for id <- listed,
        claim_id = result(works.all[id])[:claim_id],
        is_binary(claim_id),
        do: claim_id
  end

  # by type, id => the thing the system may be told: of what hangs, what hung once (for the history), the
  # claims the works closed with and the entities of the works
  defp visible(view, c, works, result_claims, linked) do
    refs =
      Enum.map(c.attachments, &{&1.type, &1.id}) ++
        for(%{detail: %{type: type, id: id}} <- c.history, do: {type, id})

    ids = Enum.group_by(Enum.uniq(refs), &elem(&1, 0), &elem(&1, 1))
    pointers = get_many(ids[:pointer] || [], view.d, view.d.pointers)
    destinations = for {_, %{destination: id}} <- pointers, is_binary(id), do: id
    entities = entities(view, Enum.uniq((ids[:entity] || []) ++ linked ++ destinations))

    %{
      claim: claims(view, (ids[:claim] || []) ++ result_claims),
      document: documents(view, ids[:document] || []),
      gap: gaps(view, ids[:gap] || []),
      pointer: Map.filter(pointers, fn {_, p} -> pointer?(view, p, entities) end),
      work: works.all,
      entity: entities
    }
  end

  defp pointer?(view, pointer, entities),
    do:
      pointer.state == :active and area(view, pointer.area) != nil and
        is_map_key(entities, pointer.destination)

  # with the marks a search result gives, without what anyone wrote about the dispute or the cause
  defp claim(claim) do
    causes = if claim.suspicion_causes != [], do: Claim.hidden_cause_mark()
    marks = Enum.filter([Claim.state_mark(claim), causes], & &1)

    Context.compact(%{
      id: claim.id,
      text: claim.text,
      type: claim.type,
      state: claim.state,
      valid_until:
        claim.valid_until && claim.valid_until |> DateTime.to_date() |> Date.to_iso8601(),
      notice: if(marks != [], do: Enum.join(marks, "; "))
    })
  end

  defp pointer(p),
    do: Context.compact(%{id: p.id, name: p.name, description: p.description, state: p.state})

  defp gap(gap), do: %{id: gap.id, question: gap.question, state: gap.state}

  defp document(doc), do: %{id: doc.id, title: doc.title}

  defp get_many([], _d, _store), do: %{}

  defp get_many(ids, d, store),
    do: Map.new(store.get_many(d.scope, Enum.uniq(ids)), &{&1.id, &1})

  defp claims(view, ids) do
    ids
    |> get_many(view.d, view.d.claims)
    |> Map.filter(fn {_, claim} ->
      found = area(view, claim.area)

      found != nil and claim.state in Claim.answer_states() and
        claim.visibility in ["public", "internal", found.policy.default_visibility]
    end)
  end

  defp documents(view, ids) do
    ids
    |> get_many(view.d, view.d.documents)
    |> Map.filter(fn {_, doc} ->
      doc.status == :active and not doc.restricted and area(view, doc.area) != nil
    end)
  end

  # a gap of no area is read by every member: a system only with every area
  defp gaps(view, ids) do
    ids
    |> get_many(view.d, view.d.gaps)
    |> Map.filter(fn {_, gap} ->
      gap.state in @gap_states and
        if(gap.area, do: area(view, gap.area) != nil, else: view.areas == :all)
    end)
  end

  # id asked => the entity shown for it: the survivor of a merge, when both it and the merged one may be told
  defp entities(view, ids) do
    for id <- ids, found = survivor(view, id, MapSet.new()), into: %{}, do: {id, found}
  end

  defp survivor(view, id, seen) do
    with false <- MapSet.member?(seen, id),
         %{} = entity <- view.d.entities.get(view.d.scope, id),
         %{} <- area(view, entity.area) do
      case entity.merged_into do
        nil -> entity
        into -> survivor(view, into, MapSet.put(seen, id))
      end
    else
      _ -> nil
    end
  end

  defp entity(e),
    do:
      Context.compact(%{
        id: e.id,
        type: e.type,
        name: e.name,
        aliases: e.aliases,
        external_id: e.external_id
      })

  defp history(view, c, works, shown) do
    Enum.flat_map(c.history, fn %{at: at, by: by, kind: kind, detail: detail} ->
      case told(kind, members(view, kind, detail), works, shown) do
        nil ->
          []

        detail ->
          [Map.merge(detail, Context.compact(%{at: time(at), by: name(view, by), kind: kind}))]
      end
    end)
  end

  # who a blocked phase went to and why a case stalled, with the names of members
  defp members(view, :blocked, %{to: to} = detail) do
    if exit?(view.phases, detail[:phase], to),
      do: detail,
      else: %{detail | to: name(view, to)}
  end

  defp members(view, :stalled, %{reason: reason} = detail),
    do: %{detail | reason: named(view, reason)}

  defp members(_view, _kind, detail), do: detail

  # whether `to` is the phase the blocked one leaves by, which may be called as a member is
  defp exit?(phases, blocked, to) do
    case Enum.find(phases, &(&1.name == blocked)) do
      nil -> Enum.any?(phases, &(&1.name == to))
      phase -> phase.blocked_exit == to and to != nil
    end
  end

  # an entry about a thing goes only with the thing
  defp told(kind, %{type: type, id: id}, _works, shown) when kind in [:attached, :detached] do
    case shown.visible[type][id] do
      nil -> nil
      thing -> %{type: type, id: thing.id}
    end
  end

  defp told(_kind, detail, works, _shown) do
    case detail do
      %{work_id: id} when is_binary(id) ->
        if is_map_key(works.all, id), do: detail, else: Map.delete(detail, :work_id)

      _ ->
        Context.compact(detail)
    end
  end

  defp step(view, step, works, shown) do
    work = works.all[step[:work_id]]

    Context.compact(%{
      phase: step[:phase],
      visit: step[:visit],
      opened_at: time(step[:opened_at]),
      closed_at: time(step[:closed_at]),
      closed_by: name(view, step[:closed_by]),
      outcome: step[:outcome],
      branch: step[:branch],
      approved_by: name(view, step[:approved_by]),
      approved_at: time(step[:approved_at]),
      work: work && work(view, work, shown)
    })
  end

  defp work(view, work, shown) do
    result = result(work)

    Context.compact(%{
      id: work.id,
      title: work.title,
      description: work.description,
      acceptance: work.acceptance,
      state: work.state,
      assignees: Enum.map(work.assignees, &name(view, &1.id)),
      role: work.role,
      result:
        work.result &&
          Context.compact(%{
            outcome: result[:outcome],
            reason: result[:reason],
            claim_id: shown.visible.claim[result[:claim_id]] && result[:claim_id]
          }),
      notes: notes(view, work)
    })
  end

  defp result(%{result: nil}), do: %{}
  defp result(%{result: result}), do: result

  defp notes(view, work) do
    view.notes[work.id]
    |> Enum.reverse()
    |> Enum.reject(& &1.removed_at)
    |> Enum.map(&%{by: name(view, &1.author), at: time(&1.at), text: &1.text})
  end

  # a reason a case stalled for starts with the id of who could not take the phase
  defp named(_view, nil), do: nil

  defp named(view, reason) do
    with [id, rest] <- String.split(reason, " ", parts: 2),
         %{^id => name} <- view.names do
      name <> " " <> rest
    else
      _ -> reason
    end
  end

  defp name(_view, nil), do: nil
  defp name(view, actor_id), do: view.names[actor_id] || actor_id

  defp time(nil), do: nil
  defp time(%DateTime{} = at), do: at |> DateTime.truncate(:second) |> DateTime.to_iso8601()
end
