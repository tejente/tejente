defmodule Tejente.Knowledge.Work.Application.Notify do
  @moduledoc """
  Assigning sends the handoff (request 17, WK6): each person or agent that is new on a work gets a handoff
  anchored to it, from whoever assigned, once and after the work is saved. Nobody has to remember.

  A handoff that cannot be sent — the assignee does not see the area, the sender is out of handoffs for the
  hour — never undoes the assignment: the answer says which failed and why. Whoever assigns themselves is
  not told. The `request_id` of each handoff comes from the request that assigned, so repeating the request
  sends nothing twice.

  The work of a phase for a role (ADR-081) sends one handoff to the role, when somebody holding it sees the
  area.

  Returns `[%{to, status}]` with status `:sent`, `:self` or `{:failed, code}`.
  """
  alias Tejente.Knowledge.Handoffs.Application.Send
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Work.Application.Waiting
  alias Tejente.Knowledge.Work.Domain.Work

  @max_text 2000

  @doc "Whether `handoff` is the one `run/6` sent for that assignment (`Work.assignment?/4`)."
  defdelegate assignment?(handoff, work_id, to, assignment), to: Work

  @spec run(Deps.t(), String.t(), map(), [String.t()], String.t(), map()) :: [map()]
  def run(%Deps{} = d, actor_id, work, assignees, request_id, opts \\ %{}) do
    # no handoff for who is nobody: the phase of an external system (ADR-143)
    for to <- assignees, to != nil do
      %{to: to, status: send_one(d, actor_id, work, to, request_id, opts)}
    end
  end

  defp send_one(_d, actor_id, _work, actor_id, _request_id, _opts), do: :self

  defp send_one(d, actor_id, work, "role:" <> _ = role, request_id, opts),
    do:
      deliver(
        d,
        actor_id,
        work,
        role,
        request_id,
        Map.put(opts, :members, holders(d, role, work))
      )

  defp send_one(d, actor_id, work, to, request_id, opts),
    do: deliver(d, actor_id, work, to, request_id, opts)

  @doc "The members holding `role` who see the area of the work."
  def holders(%Deps{} = d, role, work) do
    for actor <- d.access.actors(d.scope),
        role in actor.roles,
        Context.can_see_area?(d, actor, work.area),
        do: actor.id
  end

  defp deliver(d, actor_id, work, to, request_id, opts) do
    cmd = %{
      request_id: "#{request_id}:handoff:#{to}",
      to: to,
      agent: Work.agent_of(work, to),
      work_id: work.id,
      text: text(work, Waiting.waiting?(d, work, d.scope))
    }

    case send_handoff(d, actor_id, cmd, opts) do
      {:ok, _sent} -> :sent
      {:error, %{code: code}} -> {:failed, code}
    end
  end

  # `:network` for what an external system closed (ADR-143): it is no member who could send
  defp send_handoff(d, :network, cmd, opts), do: Send.run_as_system(d, cmd, opts)
  defp send_handoff(d, actor_id, cmd, opts), do: Send.run(d, actor_id, cmd, opts)

  defp text(work, waiting?) do
    criterion = if work.acceptance, do: "\n\nCriterio de aceptación: #{work.acceptance}", else: ""

    # before the criterion, which may be cut (WK34); what it waits for is not named: the reader may not see it
    waits =
      if waiting?,
        do:
          "\n\nEste trabajo espera a otros trabajos: todavía no se puede empezar. Confirmar este " <>
            "handoff solo dice que lo sabes.",
        else: ""

    String.slice("#{Work.assignment_opening()}#{work.title}#{waits}#{criterion}", 0, @max_text)
  end
end
