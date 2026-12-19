defmodule Tejente.Knowledge.AccessRequests.Application.Request do
  @moduledoc """
  AR1, AR2: asks for access to a door area. `cmd`: `request_id`, `area`, `reason`, `level` (`:read` by
  default, or `:propose`) and `until` (optional). The requester is the member; the key it came through is kept
  beside it. Only a door can be asked for: an invisible area answers as one that does not exist.
  """
  alias Tejente.Knowledge.AccessRequests.Application.Support
  alias Tejente.Knowledge.AccessRequests.Domain.AccessRequest
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> once(d, actor_id, cmd) end)

  defp once(d, actor_id, cmd) do
    key = Context.idempotency_key("access_request", cmd.request_id)

    case d.idempotency.get(d.scope, key) do
      nil -> new(d, actor_id, cmd, key)
      previous -> previous
    end
  end

  defp new(d, actor_id, cmd, key) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    area = door!(d, actor, cmd[:area])
    :ok = Context.writable_area!(d, area)

    attrs = %{
      id: Context.next_id(d, "areq"),
      area: area.id,
      requester: actor.id,
      agent: agent(d),
      reason: cmd[:reason],
      level: cmd[:level],
      until: cmd[:until]
    }

    request = Context.ok!(AccessRequest.new(attrs, Context.now(d)))
    :ok = clean!(d, area, request.reason)
    ctx = Context.new(d, actor)

    d.uow.in_area(d.scope, area.id, fn tx ->
      :ok = one_open!(d, tx, actor, area.id)
      :ok = d.access_requests.save_request(tx, request)
      Support.emit(ctx, tx, "AccessRequested", request)

      result = %{id: request.id, area: area.id, state: :pending}
      :ok = d.idempotency.save(tx, key, result)
      result
    end)
  end

  # What the actor does not see at all and what does not exist answer the same way (AR1).
  defp door!(d, actor, id) do
    area = id && d.areas.get(d.scope, id)

    cond do
      area && d.access.door?(d.scope, actor, area.id) ->
        area

      area && Context.can_see_area?(d, actor, area.id) ->
        Context.fail!(
          :invalid_input,
          "You can already read area #{area.id}: there is nothing to ask for"
        )

      true ->
        Context.fail!(:not_found, "Area #{id} not found")
    end
  end

  defp one_open!(d, tx, actor, area) do
    case d.access_requests.list_requests(tx, %{
           areas: [area],
           requester: actor.id,
           states: [:pending]
         }) do
      [] ->
        :ok

      [open | _] ->
        Context.fail!(
          :conflict,
          "You already have an open request for #{area}: #{open.id}. Wait for it or cancel it"
        )
    end
  end

  defp clean!(d, area, reason) do
    case d.forbidden.detect(reason, area.policy.forbidden_data) do
      [] ->
        :ok

      [f | _] ->
        Context.fail!(:forbidden_data, ~s|Forbidden data (#{f.rule}) in the reason|)
    end
  end

  defp agent(d) do
    case Context.provenance(d) do
      %{via: name} = via -> %{id: via[:via_id] || name, name: name}
      _ -> nil
    end
  end
end
