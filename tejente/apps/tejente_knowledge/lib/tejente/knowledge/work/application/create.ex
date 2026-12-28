defmodule Tejente.Knowledge.Work.Application.Create do
  @moduledoc """
  work create (request 17, WK1, WK12): a new work in an area the actor sees. `cmd`: `request_id`, `area`,
  `title`, `description`, `acceptance`, `priority` (`low`, `normal`, `high`, `urgent`), `due_at`,
  `assignees` (members: people or agents), `agent` (`%{id, name}`, one assignee only), `lease_minutes`, `links` (`%{type, id}` to claims, documents, gaps and works
  the actor sees) and `depends_on` (ids of works the actor sees that it waits for, at most 20; `Declare`).

  The title, the description and the criterion go through the forbidden data of the area, like a claim.
  Returns `{:ok, %{work_id, assigned, handoffs}}`: `assigned` is who got it and `handoffs` says, for each, whether
  the handoff anchored to the work was sent (`Notify`).
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Work.Application.{Declare, Notify, Support, Unblock}
  alias Tejente.Knowledge.Work.Domain.Work

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, opts \\ %{}),
    do: Context.run(fn -> create(d, actor_id, cmd, opts) end)

  defp create(d, actor_id, cmd, opts) do
    key = Context.idempotency_key("work_create", cmd.request_id)

    result =
      case d.idempotency.get(d.scope, key) do
        nil -> create_new(d, actor_id, cmd, key)
        previous -> previous
      end

    # The handoffs go after the work is saved, and repeating the request sends none twice (WK6).
    work = d.work.get(d.scope, result.work_id)
    handoffs = Notify.run(d, actor_id, work, result.assigned, cmd.request_id, opts)
    # what it waits for may have ended while it was being created
    if List.wrap(cmd[:depends_on]) != [], do: Unblock.works(d, [work.id])

    Map.put(result, :handoffs, handoffs)
  end

  defp create_new(d, actor_id, cmd, key) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)

    if !cmd[:area] or !Context.can_see_area?(d, actor, cmd.area),
      do: Context.fail!(:area_not_found, "Area #{cmd[:area]} not found")

    area = Context.must_area(d, cmd.area)
    :ok = Context.writable_area!(d, area)
    :ok = Context.require_level!(d, actor, area.id, :write)

    title = Support.title!(cmd[:title])
    description = Support.description!(cmd[:description])
    acceptance = Support.acceptance!(cmd[:acceptance])
    :ok = Support.forbidden!(d, area, [title, description, acceptance])
    due_at = due!(cmd[:due_at])
    assignees = Support.assignees!(d, cmd[:assignees])
    agent = Support.agent!(cmd[:agent], assignees)
    lease = Support.lease!(cmd[:lease_minutes])
    links = Support.links!(d, actor, cmd[:links])
    depends_on = Declare.ids!(cmd[:depends_on])
    locks = if depends_on == [], do: [area.id], else: [area.id, Declare.lock()]
    ctx = Context.new(d, actor)

    d.uow.in_areas(d.scope, locks, fn tx ->
      work =
        Work.create(%{
          id: Context.next_id(d, "work"),
          area: area.id,
          title: title,
          description: description,
          acceptance: acceptance,
          priority: Support.priority!(cmd[:priority]),
          due_at: due_at,
          author: actor.id,
          assignees: assignees,
          agent: agent,
          lease_minutes: lease,
          links: links,
          at: Context.now(d)
        })

      _ =
        if depends_on != [],
          do: Declare.run(d, actor, tx, work, depends_on, [], %{at: work.created_at, reason: nil})

      :ok = d.work.save(tx, work)

      Context.emit(ctx, tx, "WorkCreated", "work:#{work.id}", area.id, %{
        title: work.title,
        priority: work.priority
      })

      if assignees != [],
        do: Context.emit(ctx, tx, "WorkAssigned", "work:#{work.id}", area.id, %{to: assignees})

      result = %{work_id: work.id, assigned: assignees}
      :ok = d.idempotency.save(tx, key, result)
      result
    end)
  end

  @doc false
  def due!(nil), do: nil
  def due!(%DateTime{} = at), do: at

  def due!(value) when is_binary(value) do
    case DateTime.from_iso8601(value) do
      {:ok, at, _} -> at
      _ -> Context.fail!(:invalid_input, "due_at is an ISO 8601 date-time")
    end
  end

  def due!(_value), do: Context.fail!(:invalid_input, "due_at is an ISO 8601 date-time")
end
