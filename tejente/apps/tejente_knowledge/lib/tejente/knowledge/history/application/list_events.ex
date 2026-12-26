defmodule Tejente.Knowledge.History.Application.ListEvents do
  @moduledoc """
  What happened in the network after a cursor, for MCP events (MC7, ADR-012 categories): the same
  four kinds a subscription has (`:change`, `:expiry`, `:dispute`, `:suspicion`), for a claim or an
  area, as a list the client polls or a webhook is fed from. Read-only.

  `:custody` (ADR-043) follows documents: `%{area: id}` or `%{addressed: true}`, everything sent
  to the actor; each event carries `document` and only reaches who may see it.

  `:workflow` (WF38) follows workflows and cases: `%{area: id}` or `%{case: id}`; each event carries
  `workflow`, and `case` and `phase` when it is of a case, never a name, a reason or another text. Only
  who sees the area gets one; those of a version that waits, only who sees that version (WF5).

  `:handoff` (ADR-046) follows what is handed to the actor (`%{addressed: true}` only); each
  event carries `handoff`.

  `cmd`: `kind`, `target` (`%{claim: id}` or `%{area: id}`; a query target is not an event
  source), `cursor` (`nil` = from now) and `limit` (default 50). Returns
  `{:ok, %{events, cursor, has_more}}`: each event is `%{seq, event_id, type, at, area, claim, summary}`, never the
  event data (ADR-026), and only what the actor can see. The cursor moves past events the actor
  cannot see, so they are not read again, and it is the position to resume from. `has_more` (MC34) is
  true when the read stopped at its limit or at its scan of rows, so more may wait after that cursor.
  """
  alias Tejente.Knowledge.Cases.Domain.Case
  alias Tejente.Knowledge.Documents.Application.Viewer
  alias Tejente.Knowledge.Documents.Domain.Document
  alias Tejente.Knowledge.Handoffs.Domain.Handoff
  alias Tejente.Knowledge.Shared.Application.{Context, Deps, Routing}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Work.Domain.Work
  alias Tejente.Knowledge.Workflows.Application.Support, as: Workflows

  @scan 500
  @default_limit 50

  @doc "The event types `:workflow` gives: the list the description and `help` share."
  defdelegate workflow_types, to: Routing

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> list(d, actor_id, cmd) end)

  defp list(d, actor_id, cmd) do
    actor = Context.resolve!(d, actor_id)
    target = target!(cmd[:target])

    case cmd[:cursor] do
      nil -> %{events: [], cursor: d.events.head(d.scope), has_more: false}
      cursor -> collect(d, actor, cmd.kind, target, cursor, cmd[:limit] || @default_limit)
    end
  end

  defp target!(%{claim: id} = t) when is_binary(id), do: t
  defp target!(%{area: id} = t) when is_binary(id), do: t
  defp target!(%{case: id} = t) when is_binary(id), do: t
  defp target!(%{addressed: true} = t), do: t
  defp target!(_), do: Context.fail!(:invalid_target, "Events follow a claim or an area")

  defp collect(d, actor, kind, target, cursor, limit) do
    rows = d.events.read_after(d.scope, cursor, @scan)
    {events, last, left} = walk(rows, [], cursor, limit, &shown(d, actor, kind, target, &1, &2))
    has_more = left != [] or length(rows) == @scan
    %{events: Enum.reverse(events), cursor: last, has_more: has_more}
  end

  # The cursor ends at the last event read, shown or not, so what was skipped is not read again.
  defp walk([], acc, last, _limit, _shown), do: {acc, last, []}
  defp walk(rows, acc, last, limit, _shown) when length(acc) >= limit, do: {acc, last, rows}

  defp walk([%{seq: seq, event: event} | rest], acc, _last, limit, shown) do
    acc = if item = shown.(seq, event), do: [item | acc], else: acc
    walk(rest, acc, seq, limit, shown)
  end

  defp shown(d, actor, :custody, target, seq, %{stream: "document:" <> id} = e) do
    with :custody <- Routing.category(e.type),
         %Document{} = document <- d.documents.get(d.scope, id),
         true <- followed?(d, actor, target, document) do
      %{
        seq: seq,
        event_id: e.id,
        type: e.type,
        at: e.at,
        area: e.area,
        claim: nil,
        document: id,
        summary: "#{e.type} in #{e.area}"
      }
    else
      _ -> nil
    end
  end

  defp shown(_d, _actor, :custody, _target, _seq, _event), do: nil

  defp shown(d, actor, :handoff, %{addressed: true}, seq, %{stream: "handoff:" <> id} = e) do
    to = e.data[:to]

    with :handoff <- Routing.category(e.type),
         true <- to == actor.id or to in actor.roles,
         %Handoff{} = handoff <- d.handoffs.get(d.scope, id),
         true <- Handoff.participant?(handoff, actor) do
      %{
        seq: seq,
        event_id: e.id,
        type: e.type,
        at: e.at,
        area: e.area,
        claim: nil,
        handoff: id,
        summary: "#{e.type} in #{e.area}"
      }
    else
      _ -> nil
    end
  end

  defp shown(_d, _actor, :handoff, _target, _seq, _event), do: nil

  # Work (request 17, WK11): what happened to a work of an area, or to the work that is the actor's.
  defp shown(d, actor, :work, target, seq, %{stream: "work:" <> id} = e) do
    with :work <- Routing.category(e.type),
         %Work{} = work <- d.work.get(d.scope, id),
         true <- Context.can_see_area?(d, actor, work.area),
         true <- worked?(target, actor, work) do
      %{
        seq: seq,
        event_id: e.id,
        type: e.type,
        at: e.at,
        area: e.area,
        claim: nil,
        work: id,
        summary: "#{e.type} in #{e.area}"
      }
    else
      _ -> nil
    end
  end

  defp shown(_d, _actor, :work, _target, _seq, _event), do: nil

  defp shown(d, actor, :workflow, target, seq, %{stream: "case:" <> id} = e) do
    with :workflow <- Routing.category(e.type),
         %Case{} = c <- d.cases.get(d.scope, id),
         true <- Context.can_see_area?(d, actor, c.area),
         true <- cased?(target, c) do
      of_workflow(seq, e, %{workflow: c.workflow_id, case: id, phase: e.data[:phase]})
    else
      _ -> nil
    end
  end

  defp shown(d, actor, :workflow, %{area: area}, seq, %{stream: "workflow:" <> id} = e) do
    with :workflow <- Routing.category(e.type),
         true <- e.area == area,
         {_workflow, _versions} <- Workflows.seen(d, actor, id, d.scope),
         true <- told_version?(d, actor, e) do
      of_workflow(seq, e, %{workflow: id})
    else
      _ -> nil
    end
  end

  defp shown(_d, _actor, :workflow, _target, _seq, _event), do: nil

  defp shown(d, actor, kind, target, seq, e) do
    claim_id = claim_of(e)

    with ^kind <- Routing.category(e.type),
         true <- matches?(target, e, claim_id),
         true <- visible?(d, actor, e, claim_id) do
      %{
        seq: seq,
        event_id: e.id,
        type: e.type,
        at: e.at,
        area: e.area,
        claim: claim_id,
        summary: "#{e.type} in #{e.area}"
      }
    else
      _ -> nil
    end
  end

  # A retirement is still news to whoever could see the document before it.
  defp followed?(d, actor, target, document) do
    document = %{document | status: :active}
    viewer = Viewer.of(d, actor, document.area)

    Document.visible?(document, viewer) and
      case target do
        %{area: area} -> document.area == area
        %{addressed: true} -> Document.addressed_to?(document, viewer)
        _ -> false
      end
  end

  defp worked?(%{addressed: true}, actor, work),
    do: work.author == actor.id or Work.assignee?(work, actor.id)

  defp worked?(%{area: area}, _actor, work), do: work.area == area
  defp worked?(_target, _actor, _work), do: false

  defp of_workflow(seq, e, ids),
    do:
      Map.merge(
        %{
          seq: seq,
          event_id: e.id,
          type: e.type,
          at: e.at,
          area: e.area,
          claim: nil,
          summary: "#{e.type} in #{e.area}"
        },
        Context.compact(ids)
      )

  defp cased?(%{case: id}, c), do: c.id == id
  defp cased?(%{area: area}, c), do: c.area == area
  defp cased?(_target, _c), do: false

  # WF5: that a version was proposed or rejected is told only to who sees that version
  defp told_version?(d, actor, %{type: type, data: %{version_id: id}})
       when type in ["WorkflowProposed", "WorkflowRejected"] do
    version = d.workflows.get_version(d.scope, id)
    version != nil and Workflows.version_seen?(d, actor, version)
  end

  defp told_version?(_d, _actor, %{type: type}),
    do: type not in ["WorkflowProposed", "WorkflowRejected"]

  defp claim_of(%{stream: "claim:" <> id}), do: id
  defp claim_of(_), do: nil

  defp matches?(%{claim: id}, _e, claim_id), do: id == claim_id
  defp matches?(%{area: area}, e, _claim_id), do: e.area == area

  defp visible?(d, actor, e, claim_id) do
    item =
      case claim_id && d.claims.get(d.scope, claim_id) do
        %{} = claim -> %{area: claim.area, context: claim.context, visibility: claim.visibility}
        _ -> %{area: e.area, context: [], visibility: "internal"}
      end

    d.access.can_see?(d.scope, actor, item)
  end
end
