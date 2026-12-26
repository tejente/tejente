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

  `knowledge.workflow` (MC37) follows workflows and cases: exactly one of `area` or `case`; it needs
  `knowledge.workflow.read` and `knowledge.work.read`, as `case-get` does. Payload: `{type, area, workflow,
  case, phase, summary}`, without what does not apply and never a name, a reason or another text.

  Arguments (`inputSchema`) of the four kinds of notice: exactly one of `claim` or `area`. Payload:
  `{type, area, claim, summary}`, never the event data; the client reads the claim with `search` or `history`.

  What is open goes by what is true now (MC38, MC39, ADR-126): before each read of a stream or webhook,
  `authorize/3` and the read take the configuration of the network as it is (`ConfigCache`, a few seconds
  old at most), and `authorize/3` asks for the key or OAuth connection: of a webhook the one that subscribed
  or refreshed it last (MC36, ADR-124), of a stream the one that opened it. A request (a poll, the opening of
  a stream or webhook) goes by what `connect/2` has just built.
  """
  alias Phantom.Event
  alias Tejente.Knowledge.History.Application.ListEvents
  alias Tejente.Knowledge.Infrastructure.EventSubscriptions
  alias Tejente.Knowledge.Shared.Application.{Context, Permissions}
  alias Tejente.Shared.Authorization
  alias TejenteWeb.{Composition, Listen}
  alias TejenteWeb.Mcp.{ConfigCache, Deliveries, WebhookStore}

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

  @workflow "knowledge.workflow"
  @workflow_permissions [
    Permissions.fetch!("knowledge.workflow.read"),
    @work_permission
  ]

  def kinds, do: @kinds

  @doc "What `events/list` says of `knowledge.workflow`: every type it gives, from the list of the code."
  def workflow_description,
    do:
      "A case started, changed phase, was blocked or ended, or a version of a workflow changed. Give area " <>
        "or case. Types: #{Enum.join(ListEvents.workflow_types(), ", ")}. help of workflow says what each means."

  @doc "The events `events/list` does not show to `actor`, who could not follow them."
  def hidden_from(actor),
    do:
      if(Enum.all?(@workflow_permissions, &Authorization.allowed?(actor, &1)),
        do: [],
        else: [@workflow]
      )

  @doc "JSON Schema of the arguments of the event type `name`; `knowledge.handoff` takes none (MC35)."
  def input_schema("knowledge.handoff"),
    do: %{type: "object", properties: %{}, additionalProperties: false}

  def input_schema(@workflow) do
    %{
      type: "object",
      properties: %{
        area: %{type: "string", description: "Follow the workflow and the cases of an area."},
        case: %{type: "string", description: "Follow one case."}
      },
      additionalProperties: false
    }
  end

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
        workflow: %{type: "string"},
        case: %{type: "string"},
        phase: %{type: "string"},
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
  def knowledge_workflow(args, cursor, session), do: feed(:workflow, args, cursor, session)

  defp feed(kind, args, cursor, session) do
    case delivery(session) do
      :request -> read(kind, args, cursor, session, session.assigns.deps)
      delivery -> delivered(delivery, kind, args, cursor, session)
    end
  end

  # Which of the three reads: a webhook delivery carries a lease (ADR-112), a request is answered by the
  # process of its session and a stream reads later from one of its own. What is not surely a request is
  # taken as open, which checks more.
  defp delivery(%{assigns: %{lease: lease}}), do: {:webhook, lease}
  defp delivery(%{pid: pid}) when pid == self(), do: :request
  defp delivery(_session), do: :stream

  # What `authorize/3` marked for this read: nothing is read and the cursor stays.
  defp delivered(delivery, kind, args, cursor, session) do
    case Process.delete(__MODULE__) do
      :unknown -> {:error, unavailable()}
      # its connection cannot get in (MC36), or the webhook waits for its member or network (MC38)
      :held -> nothing(cursor)
      nil -> read_now(delivery, kind, args, cursor, session)
    end
  rescue
    _ -> {:error, unavailable()}
  catch
    :exit, _ -> {:error, unavailable()}
  end

  defp read_now(delivery, kind, args, cursor, session) do
    case current(delivery, session, &ConfigCache.load_config/1) do
      {:ok, deps} -> kind |> read(args, cursor, session, deps) |> sent(delivery, cursor)
      # gone since it was authorized: the next check says what that means
      _ -> nothing(cursor)
    end
  end

  defp nothing(cursor), do: {:ok, Event.batch([], cursor: cursor)}

  # A webhook posts only what it reads while its server holds the row; otherwise it keeps its cursor. It
  # never tells the library that more wait (MC34): the library would read the next page at once, without
  # waiting for the posts under way, so a whole backlog would be posted at the same time.
  defp sent(read, {:webhook, lease}, cursor), do: read |> while_held(lease, cursor) |> one_page()
  defp sent(read, :stream, _cursor), do: read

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

  defp read(kind, args, cursor, session, deps) do
    with {:ok, target} <- target(kind, args),
         {:ok, position} <- position(cursor),
         {:ok, %{events: events, cursor: next, has_more: has_more}} <-
           ListEvents.run(deps, session.assigns.member.id, %{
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

  # MC38: the configuration of the network as it is now. Only a clear answer says that the member or the
  # network is gone: a configuration that cannot be read, or is not valid, raises and nothing is read.
  defp current(delivery, %{assigns: %{network: network, member: member} = assigns}, load) do
    case load.(network) do
      {:ok, config, status} ->
        cond do
          status == :deleted or not is_map_key(config.actors, member.id) ->
            absent(delivery)

          # as its rebuild: a webhook posts only in an active network, a stream reads as a poll does
          status != :active and delivery != :stream ->
            :held

          true ->
            acting = assigns[:actor] && {member.id, assigns.actor}
            {:ok, Composition.deps(network, config, acting: acting)}
        end

      {:error, {:not_found, _, _}} ->
        absent(delivery)
    end
  end

  # a stream ends; a webhook keeps its row and goes on if they come back
  defp absent(:stream), do: :gone
  defp absent({:webhook, _lease}), do: :held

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
            workflow: e[:workflow],
            case: e[:case],
            phase: e[:phase],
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

  defp target(:workflow, %{"area" => id} = args) when is_binary(id) and map_size(args) == 1,
    do: {:ok, %{area: id}}

  defp target(:workflow, %{"case" => id} = args) when is_binary(id) and map_size(args) == 1,
    do: {:ok, %{case: id}}

  defp target(:workflow, _args),
    do: {:error, Phantom.Request.invalid_params(%{message: "give area or case"})}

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
  Visibility at subscribe time and before every delivery: the claim, the area or the case must be one the
  caller can see; otherwise it is as if it did not exist. The key must also carry
  `knowledge.claim.subscribe` (ADR-034), or the permissions of its kind.
  """
  def authorize(name, args, session) do
    permissions = permissions(name)

    case missing(permissions, &key_allowed?(session, &1)) do
      nil -> still_visible?(name, args, permissions, session)
      permission -> refused(permission)
    end
  end

  defp permissions("knowledge.custody"), do: [@document_permission]
  defp permissions("knowledge.handoff"), do: [@handoff_permission]
  defp permissions("knowledge.work"), do: [@work_permission]
  defp permissions(@workflow), do: @workflow_permissions
  defp permissions(_name), do: [@permission]

  defp missing(permissions, allowed?), do: Enum.find(permissions, &(not allowed?.(&1)))

  defp refused(permission),
    do: {:error, "This API key does not hold the permission #{permission}"}

  # An open stream or webhook asks before every read. A database that does not answer is no refusal, which
  # would end it for good: the read that follows gives nothing instead (MC29, MC39).
  defp still_visible?(name, args, permissions, session) do
    case delivery(session) do
      :request -> visible?(name, args, session, session.assigns.deps)
      delivery -> still_open?(delivery, name, args, permissions, session)
    end
  end

  defp still_open?(delivery, name, args, permissions, session) do
    Process.delete(__MODULE__)

    case key_now(delivery, permissions, session) do
      :stands -> visible_now(delivery, name, args, session)
      {:ended, permission} -> refused(permission)
      :changed -> unknown()
      :held -> held()
    end
  rescue
    _ -> unknown()
  catch
    :exit, _ -> unknown()
  end

  # An entry kept from before may be older than what was just opened, and refuse what has been given since:
  # only the configuration as it is now ends a delivery.
  defp visible_now(delivery, name, args, session) do
    with {:error, _} <- judged(delivery, name, args, session, &ConfigCache.load_config/1),
         do: judged(delivery, name, args, session, &ConfigCache.reload/1)
  end

  defp judged(delivery, name, args, session, load) do
    case current(delivery, session, load) do
      {:ok, deps} -> visible?(name, args, session, deps)
      :held -> held()
      :gone -> {:error, "No longer a member of this network"}
    end
  end

  defp key_now({:webhook, lease}, permissions, _session), do: stored_key(lease, permissions)

  # MC39: a stream has the key of the request that opened it. Without a key id there is nothing to ask.
  defp key_now(:stream, permissions, %{assigns: assigns}) do
    with {key_id, user_id} when is_binary(key_id) <- WebhookStore.key_of(assigns),
         answer when answer != :held <-
           Listen.standing_key(key_id, user_id, assigns.network),
         permission when not is_nil(permission) <- missing(permissions, &holds?(answer, &1)) do
      {:ended, permission}
    else
      :held -> :held
      _ -> :stands
    end
  end

  # MC36: the key is the one the row holds now, not one the delivery remembers, as a refresh on any server
  # writes there. The library posts `terminated` for every refusal, so the row is removed here, and only as
  # it was judged: a refresh since then keeps it, and this read gives nothing. A row from before MC36 has no
  # key, and a row that is gone is left to `Deliveries.may_post?/1`.
  defp stored_key(lease, permissions) do
    case EventSubscriptions.key(lease.network, lease.id) do
      %{key_id: key_id} = stored when is_binary(key_id) ->
        judge(
          Listen.standing_key(key_id, stored.user_id, lease.network),
          stored,
          lease,
          permissions
        )

      _ ->
        :stands
    end
  end

  defp judge(:held, _stored, _lease, _permissions), do: :held

  defp judge(answer, stored, lease, permissions) do
    lost = missing(permissions, &holds?(answer, &1))

    cond do
      is_nil(lost) ->
        :stands

      EventSubscriptions.delete_unchanged(lease.network, lease.id, lease, stored.version) ->
        Deliveries.ended(lease.id)
        {:ended, lost}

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
  # key actor, and `still_visible?/4` asks for the stored one.
  defp key_allowed?(%{assigns: %{actor: actor}}, permission) when not is_nil(actor),
    do: Authorization.allowed?(actor, permission)

  defp key_allowed?(_session, _permission), do: true

  # A case of an area the caller cannot see answers as one that does not exist. Arguments that are not one
  # area or one case read nothing: `read/5` refuses them.
  defp visible?(@workflow, %{"area" => id} = args, session, d)
       when map_size(args) == 1 and is_binary(id),
       do: in_area(d, session, fn -> id end)

  defp visible?(@workflow, %{"case" => id} = args, session, d)
       when map_size(args) == 1 and is_binary(id),
       do: in_area(d, session, fn -> case_area(d, id) end)

  defp visible?(@workflow, _args, _session, _d), do: :ok

  defp visible?(_name, args, _session, _d)
       when not is_map_key(args, "claim") and not is_map_key(args, "area"),
       do: :ok

  defp visible?(_name, args, session, d) do
    with {:ok, actor} <- d.access.resolve(d.scope, session.assigns.member.id),
         {:ok, item} <- item(d, args),
         true <- d.access.can_see?(d.scope, actor, item) do
      :ok
    else
      _ -> {:error, "No access to this claim or area"}
    end
  end

  defp in_area(d, session, area) do
    with {:ok, actor} <- d.access.resolve(d.scope, session.assigns.member.id),
         true <- Context.can_see_area?(d, actor, area.()) do
      :ok
    else
      _ -> {:error, "No access to this area or case"}
    end
  end

  defp case_area(d, id) do
    case d.cases.get(d.scope, id) do
      nil -> nil
      c -> c.area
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
