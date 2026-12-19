defmodule Tejente.Knowledge.Subscriptions.Application.Subscribe do
  @moduledoc """
  subscribe: be notified when something changes, expires, is disputed or
  becomes suspect (ADR-012). Matching happens when
  events are emitted (`Tejente.Shared.Application.Routing`).

  `cmd` (snake_case): `request_id`, `target`
  (`%{claim: id}`, `%{area: id, tag: tag}` or `%{query: text, areas: [id]}`),
  `events` (default all four), `until` (default 90 days, at most one year) or
  `cancel` (one of the actor's subscriptions).

  Returns `{:ok, %{subscription_id, events, until, merged}}` or
  `{:ok, %{cancelled: id}}`, or `{:error, %DomainError{}}`.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.{DomainError, IsoDuration}
  alias Tejente.Knowledge.Subscriptions.Domain.Subscription

  @default_subscription "P90D"
  @max_subscription "P1Y"
  @all_events [:change, :expiry, :dispute, :suspicion]

  def default_subscription, do: @default_subscription
  def max_subscription, do: @max_subscription

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> subscribe(d, actor_id, cmd) end)

  defp writer!(d, actor_id) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    actor
  end

  defp subscribe(d, actor_id, cmd) do
    key = Context.idempotency_key("subscribe", cmd.request_id)

    case d.idempotency.get(d.scope, key) do
      nil -> subscribe_new(d, writer!(d, actor_id), cmd, key)
      previous -> previous
    end
  end

  defp subscribe_new(d, actor, %{cancel: id} = _cmd, key) when is_binary(id) do
    ctx = Context.new(d, actor)
    sub = d.subscriptions.get(d.scope, id)

    if !sub or sub.recipient != actor.id,
      do: Context.fail!(:not_found, "Subscription #{id} not found")

    d.uow.in_areas(d.scope, [], fn tx ->
      :ok = d.subscriptions.remove(tx, sub.id)
      Context.emit(ctx, tx, "SubscriptionCancelled", "subscription:#{sub.id}", nil, %{})
      res = %{cancelled: sub.id}
      :ok = d.idempotency.save(tx, key, res)
      res
    end)
  end

  defp subscribe_new(d, actor, cmd, key) do
    if !cmd[:target], do: Context.fail!(:invalid_input, "Give a target or cancel")
    events = Enum.uniq(if cmd[:events] in [nil, []], do: @all_events, else: cmd.events)

    if Enum.any?(events, &(&1 not in @all_events)),
      do:
        Context.fail!(
          :invalid_input,
          "events must be among #{Enum.join(@all_events, ", ")}"
        )

    until = validate_until(d, cmd[:until])
    # Resolve the target, check visibility, and embed queries before any transaction (ADR-009).
    {target, lock_area} = resolve_target(d, actor, cmd.target)
    ctx = Context.new(d, actor)

    d.uow.in_areas(d.scope, List.wrap(lock_area), fn tx ->
      same = d.subscriptions.find_same(tx, actor.id, target)

      sub =
        if same,
          do: %{
            same
            | target: target,
              events: Enum.uniq(same.events ++ events),
              until: Enum.max([same.until, until], DateTime)
          },
          else: %Subscription{
            id: Context.next_id(d, "subscription"),
            recipient: actor.id,
            target: target,
            events: events,
            until: until
          }

      :ok = d.subscriptions.save(tx, sub)
      type = if same, do: "SubscriptionExtended", else: "SubscriptionCreated"

      Context.emit(ctx, tx, type, "subscription:#{sub.id}", lock_area, %{
        events: sub.events,
        until: sub.until
      })

      res = %{subscription_id: sub.id, events: sub.events, until: sub.until, merged: same != nil}
      :ok = d.idempotency.save(tx, key, res)
      res
    end)
  end

  defp validate_until(d, wanted) do
    now = Context.now(d)
    until = wanted || IsoDuration.add(now, IsoDuration.new!(@default_subscription))
    max = IsoDuration.add(now, IsoDuration.new!(@max_subscription))

    if DateTime.compare(until, now) != :gt or DateTime.compare(until, max) == :gt,
      do:
        Context.fail!(
          :invalid_input,
          "until must be in the future and at most one year away"
        )

    until
  end

  defp resolve_target(d, actor, %{claim: id}) do
    claim = d.claims.get(d.scope, id)

    if !claim or !Context.can_see?(d, actor, claim),
      do: Context.fail!(:not_found, "Claim #{id} not found")

    {%{claim: claim.id}, claim.area}
  end

  defp resolve_target(d, actor, %{area: id} = t) do
    area = Context.must_area(d, id)

    if !Context.can_see?(d, actor, %{
         area: area.id,
         context: [],
         visibility: area.policy.default_visibility
       }),
       do: Context.fail!(:area_not_found, "Area #{id} not found")

    target = if t[:tag] in [nil, ""], do: %{area: area.id}, else: %{area: area.id, tag: t.tag}
    {target, area.id}
  end

  defp resolve_target(d, actor, t) do
    query = String.trim(t[:query] || "")
    if query == "", do: Context.fail!(:invalid_input, "query must not be empty")

    for a <- t[:areas] || [],
        not Context.can_see_area?(d, actor, a),
        do: Context.fail!(:area_not_found, "Area #{a} not found")

    [vector] = Context.embed!(d, [query], :query)
    target = %{query: query, vector: vector, model: d.embedder.model(d.scope)}
    target = if t[:areas] in [nil, []], do: target, else: Map.put(target, :areas, t.areas)
    {target, nil}
  end
end
