defmodule Tejente.Knowledge.Follows.Application.Subscribe do
  @moduledoc """
  workflow subscribe (WF39, WF40): the person follows the changes of a workflow by e-mail. `cmd`:
  `request_id`, `area` or `id` (of the workflow) and `events` (`[%{event:, phases:}]`). Subscribing again adds
  events and replaces those repeated. Returns `{:ok, %{subscription_id, workflow_id, workflow, area, events,
  mail}}`, with `mail_note` when nothing can be sent.
  """
  alias Tejente.Knowledge.Follows.Application.Support
  alias Tejente.Knowledge.Follows.Domain.Follow
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Workflows.Application.Support, as: Workflows
  alias Tejente.Knowledge.Workflows.Domain.Workflow

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}) do
    with {:ok, result} <- Context.run(fn -> once(d, actor_id, cmd) end),
         do: {:ok, Support.with_mail(d, actor_id, result)}
  end

  defp once(d, actor_id, cmd) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    key = Context.idempotency_key("workflow_subscribe", cmd.request_id)

    case d.idempotency.get(d.scope, key) do
      nil -> subscribe(d, actor, cmd, key)
      previous -> previous
    end
  end

  defp subscribe(d, actor, cmd, key) do
    workflow = workflow!(d, actor, cmd)
    :ok = followable!(d, workflow)
    entries = Support.entries!(d, workflow.id, cmd[:events])

    d.uow.in_area(d.scope, workflow.area, fn tx ->
      now = Context.now(d)

      follow =
        case d.follows.find(tx, actor.id, workflow.id) do
          nil ->
            Follow.new(%{
              id: Context.next_id(d, "wfsub"),
              recipient: actor.id,
              workflow_id: workflow.id,
              area: workflow.area,
              events: entries,
              at: now
            })

          follow ->
            Follow.add(follow, entries, now)
        end

      :ok = d.follows.save(tx, follow)
      result = Support.view(d, actor, follow)
      :ok = d.idempotency.save(tx, key, result)
      result
    end)
  end

  # by id, or the one of an area; what the person does not see does not exist
  defp workflow!(d, actor, cmd) do
    case {cmd[:id], cmd[:area]} do
      {id, nil} when is_binary(id) ->
        {workflow, _} = Workflows.visible!(d, actor, id, d.scope)
        workflow

      {nil, area} when is_binary(area) ->
        {workflow, _} = Workflows.of_area!(d, actor, area)
        workflow

      _ ->
        Context.fail!(:invalid_input, "subscribe takes id or area, one of them")
    end
  end

  # an archived one with no case left has nothing more to tell
  defp followable!(d, %Workflow{state: :archived} = workflow) do
    open = d.cases.list(d.scope, %{areas: [workflow.area], states: [:open]})

    if Enum.any?(open, &(&1.workflow_id == workflow.id)),
      do: :ok,
      else:
        Context.fail!(
          :invalid_transition,
          "Workflow #{workflow.id} is archived and none of its cases is open: there is nothing to follow"
        )
  end

  defp followable!(_d, _workflow), do: :ok
end
