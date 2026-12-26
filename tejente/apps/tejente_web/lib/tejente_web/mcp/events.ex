defmodule TejenteWeb.Mcp.Events do
  @moduledoc """
  The event types of the MCP Events extension (MC7, ADR-012 categories) and who may follow them:
  one per kind of notice, over `Tejente.Knowledge.History.Application.ListEvents`, so the same feed serves
  poll, push and webhooks. The cursor is the position in the network's event store.

  `knowledge.custody` (ADR-043) follows documents: `area` is optional, and without it everything
  addressed to the caller; it needs `knowledge.document.read`.

  `knowledge.work` (request 17) follows work: `area` is optional, and without it the work that is the caller's
  (as author or assignee); it needs `knowledge.work.read`.

  `knowledge.handoff` (ADR-046) takes no argument: what is handed to the caller; it needs
  `knowledge.handoff.read`.

  Arguments (`inputSchema`): exactly one of `claim` or `area`. Payload: `{type, area, claim,
  summary}`, never the event data; the client reads the claim with `search` or `history`.

  A webhook also ends with the API key or OAuth connection that subscribed or refreshed it last (MC36,
  ADR-124): before each read, `authorize/3` asks for it as it is now.
  """
  alias Phantom.Event
  alias Tejente.Knowledge.History.Application.ListEvents
  alias Tejente.Knowledge.Infrastructure.EventSubscriptions
  alias Tejente.Knowledge.Shared.Application.Permissions
  alias Tejente.Shared.Authorization
  alias TejenteWeb.Listen
  alias TejenteWeb.Mcp.Deliveries

  @permission Permissions.fetch!("knowledge.claim.subscribe")

  @kinds %{
    "knowledge.change" => :change,
    "knowledge.expiry" => :expiry,
    "knowledge.dispute" => :dispute,
    "knowledge.suspicion" => :suspicion
  }

  @document_permission Permissions.fetch!("knowledge.document.read")
  @handoff_permission Permissions.fetch!("knowledge.handoff.read")
  @work_permission Permissions.fetch!("knowledge.work.read")

  def kinds, do: @kinds

  @doc "JSON Schema of the arguments of the event type `name`; `knowledge.handoff` takes none (MC35)."
  def input_schema("knowledge.handoff"),
    do: %{type: "object", properties: %{}, additionalProperties: false}

  def input_schema(_name) do
    %{
      type: "object",
      properties: %{
        claim: %{type: "string", description: "Follow one claim."},
        area: %{type: "string", description: "Follow an area."}
      },
      additionalProperties: false
    }
  end

  @doc "JSON Schema of `data` of every event."
  def payload_schema do
    %{
      type: "object",
      properties: %{
        type: %{type: "string"},
        area: %{type: "string"},
        claim: %{type: "string"},
        document: %{type: "string"},
        handoff: %{type: "string"},
        work: %{type: "string"},
        summary: %{type: "string"}
      }
    }
  end

  def knowledge_change(args, cursor, session), do: feed(:change, args, cursor, session)
  def knowledge_expiry(args, cursor, session), do: feed(:expiry, args, cursor, session)
  def knowledge_dispute(args, cursor, session), do: feed(:dispute, args, cursor, session)
  def knowledge_suspicion(args, cursor, session), do: feed(:suspicion, args, cursor, session)
  def knowledge_custody(args, cursor, session), do: feed(:custody, args, cursor, session)
  def knowledge_handoff(args, cursor, session), do: feed(:handoff, args, cursor, session)
  def knowledge_work(args, cursor, session), do: feed(:work, args, cursor, session)

  # A webhook delivery (its session carries a lease, ADR-112) posts only what it reads while its server
  # holds the row; otherwise it reads nothing and keeps its cursor. A poll or a stream just reads.
  # It never tells the library that more wait (MC34): the library would read the next page at once, without
  # waiting for the posts under way, so a whole backlog would be posted at the same time.
  defp feed(kind, args, cursor, %{assigns: %{lease: lease}} = session) do
    case Process.delete(__MODULE__) do
      :unknown -> {:error, unavailable()}
      # its connection cannot get in (MC36): nothing is read and the cursor stays
      :held -> {:ok, Event.batch([], cursor: cursor)}
      nil -> kind |> read(args, cursor, session) |> while_held(lease, cursor) |> one_page()
    end
  rescue
    _ -> {:error, unavailable()}
  catch
    :exit, _ -> {:error, unavailable()}
  end

  defp feed(kind, args, cursor, session), do: read(kind, args, cursor, session)

  # a read that found nothing asks nothing more of the database
  defp while_held({:ok, %{events: [], truncated: false, has_more: false}} = nothing, _, _),
    do: nothing

  defp while_held({:ok, batch}, lease, cursor) do
    if Deliveries.may_post?(lease),
      do: {:ok, batch},
      else: {:ok, Event.batch([], cursor: cursor)}
  end

  defp while_held(error, _lease, _cursor), do: error

  defp one_page({:ok, batch}), do: {:ok, %{batch | has_more: false}}
  defp one_page(error), do: error

  defp unavailable, do: Phantom.Request.internal_error("The events could not be read")

  defp read(kind, args, cursor, session) do
    with {:ok, target} <- target(kind, args),
         {:ok, position} <- position(cursor),
         {:ok, %{events: events, cursor: next, has_more: has_more}} <-
           ListEvents.run(session.assigns.deps, session.assigns.member.id, %{
             kind: kind,
             target: target,
             cursor: position
           }) do
      {:ok,
       Event.batch(Enum.map(events, &occurrence/1), cursor: to_string(next), has_more: has_more)}
    else
      {:error, %{code: _} = error}
      when is_map_key(error, :message) and not is_map_key(error, :__struct__) ->
        {:error, error}

      {:error, %Tejente.Knowledge.Shared.Domain.DomainError{message: message}} ->
        {:error, Phantom.Request.invalid_params(%{message: message})}

      {:error, error} ->
        {:error, error}
    end
  end

  defp occurrence(e) do
    [
      event_id: e.event_id,
      # when it happened, not when it is read: clients order by it and `maxAgeMs` counts from it (MC33)
      timestamp: e.at,
      cursor: to_string(e.seq),
      data:
        Map.reject(
          %{
            type: e.type,
            area: e.area,
            claim: e.claim,
            document: e[:document],
            handoff: e[:handoff],
            work: e[:work],
            summary: e.summary
          },
          fn {_k, v} -> is_nil(v) end
        )
    ]
  end

  defp target(:custody, %{"area" => id}) when is_binary(id), do: {:ok, %{area: id}}
  defp target(:custody, args) when map_size(args) == 0, do: {:ok, %{addressed: true}}
  defp target(:custody, _args), do: target(nil, %{})
  defp target(:work, %{"area" => id}) when is_binary(id), do: {:ok, %{area: id}}
  defp target(:work, args) when map_size(args) == 0, do: {:ok, %{addressed: true}}
  defp target(:work, _args), do: target(nil, %{})
  defp target(:handoff, args) when map_size(args) == 0, do: {:ok, %{addressed: true}}
  defp target(:handoff, _args), do: target(nil, %{})
  defp target(_kind, args), do: target(args)

  defp target(%{"claim" => id}) when is_binary(id), do: {:ok, %{claim: id}}
  defp target(%{"area" => id}) when is_binary(id), do: {:ok, %{area: id}}
  defp target(_), do: {:error, Phantom.Request.invalid_params(%{message: "give claim or area"})}

  defp position(nil), do: {:ok, nil}

  defp position(cursor) do
    case Integer.parse(cursor) do
      {n, ""} when n >= 0 ->
        {:ok, n}

      _ ->
        {:error, Phantom.Request.invalid_params(%{cursor: "is not a position of this network"})}
    end
  end

  @doc """
  Visibility at subscribe time and before every delivery: the claim or the area must be one the
  caller can see; otherwise it is as if it did not exist. The key must also carry
  `knowledge.claim.subscribe` (ADR-034).
  """
  def authorize(name, args, session) do
    permission =
      case name do
        "knowledge.custody" -> @document_permission
        "knowledge.handoff" -> @handoff_permission
        "knowledge.work" -> @work_permission
        _ -> @permission
      end

    if key_allowed?(session, permission),
      do: still_visible?(args, permission, session),
      else: refused(permission)
  end

  defp refused(permission),
    do: {:error, "This API key does not hold the permission #{permission}"}

  # A delivery asks before every read. A database that does not answer is no refusal, which would end the
  # subscription for good: the read that follows gives nothing instead (MC29).
  defp still_visible?(args, permission, %{assigns: %{lease: lease}} = session) do
    Process.delete(__MODULE__)

    case stored_key(lease, permission) do
      :stands -> visible?(args, session)
      :ended -> refused(permission)
      :changed -> unknown()
      :held -> held()
    end
  rescue
    _ -> unknown()
  catch
    :exit, _ -> unknown()
  end

  defp still_visible?(args, _permission, session), do: visible?(args, session)

  # MC36: the key is the one the row holds now, not one the delivery remembers, as a refresh on any server
  # writes there. The library posts `terminated` for every refusal, so the row is removed here, and only as
  # it was judged: a refresh since then keeps it, and this read gives nothing. A row from before MC36 has no
  # key, and a row that is gone is left to `Deliveries.may_post?/1`.
  defp stored_key(lease, permission) do
    case EventSubscriptions.key(lease.network, lease.id) do
      %{key_id: key_id} = stored when is_binary(key_id) ->
        judge(
          Listen.standing_key(key_id, stored.user_id, lease.network),
          stored,
          lease,
          permission
        )

      _ ->
        :stands
    end
  end

  defp judge(:held, _stored, _lease, _permission), do: :held

  defp judge(answer, stored, lease, permission) do
    cond do
      holds?(answer, permission) ->
        :stands

      EventSubscriptions.delete_unchanged(lease.network, lease.id, lease, stored.version) ->
        Deliveries.ended(lease.id)
        :ended

      true ->
        :changed
    end
  end

  defp holds?({:ok, key}, permission), do: Authorization.allowed?(key, permission)
  defp holds?(:error, _permission), do: false

  defp unknown, do: marked(:unknown)
  defp held, do: marked(:held)

  # the subscription lives, and the read that follows is told why it reads nothing
  defp marked(why) do
    Process.put(__MODULE__, why)
    :ok
  end

  # A webhook delivery rebuilds the session from the stored subscription: it has no
  # key actor, and `still_visible?/3` asks for the stored one.
  defp key_allowed?(%{assigns: %{actor: actor}}, permission) when not is_nil(actor),
    do: Authorization.allowed?(actor, permission)

  defp key_allowed?(_session, _permission), do: true

  defp visible?(args, _session)
       when not is_map_key(args, "claim") and not is_map_key(args, "area"),
       do: :ok

  defp visible?(args, session) do
    d = session.assigns.deps

    with {:ok, actor} <- d.access.resolve(d.scope, session.assigns.member.id),
         {:ok, item} <- item(d, args),
         true <- d.access.can_see?(d.scope, actor, item) do
      :ok
    else
      _ -> {:error, "No access to this claim or area"}
    end
  end

  defp item(d, %{"claim" => id}) do
    case d.claims.get(d.scope, id) do
      nil -> :error
      claim -> {:ok, %{area: claim.area, context: claim.context, visibility: claim.visibility}}
    end
  end

  defp item(d, %{"area" => id}) do
    case d.areas.get(d.scope, id) do
      nil -> :error
      area -> {:ok, %{area: area.id, context: [], visibility: "internal"}}
    end
  end

  defp item(_d, _args), do: :error
end
