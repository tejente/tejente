defmodule Tejente.Knowledge.Cases.Application.Start do
  @moduledoc """
  workflow case-start (WF12): a new case on the workflow of an area, born with its approved version, and the
  work of its first phase. `cmd`: `request_id`, `area` or `id` (of the workflow), and `name`. Whoever writes in
  the area starts one. While a published form of the area has that destination, `case-start` is refused:
  the cases of the workflow come from it (FM44). Returns `{:ok, %{case_id, work_id, phase, version, handoffs}}`.
  """
  alias Tejente.Knowledge.Cases.Application.Support
  alias Tejente.Knowledge.Cases.Domain.Case
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Work.Application.Notify
  alias Tejente.Knowledge.Workflows.Domain.{Workflow, WorkflowVersion}

  @max_name 200

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, opts \\ %{}),
    do: Context.run(fn -> start(d, actor_id, cmd, opts) end)

  defp start(d, actor_id, cmd, opts) do
    key = Context.idempotency_key("case_start", cmd.request_id)

    {notify, result} =
      case d.idempotency.get(d.scope, key) do
        nil -> start_new(d, actor_id, cmd, key)
        previous -> previous
      end
      |> Map.pop!(:notify)

    work = d.work.get(d.scope, result.work_id)
    handoffs = Notify.run(d, actor_id, work, [notify], cmd.request_id, opts)
    Map.put(result, :handoffs, handoffs)
  end

  defp start_new(d, actor_id, cmd, key) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)
    {workflow, version} = workflow!(d, actor, cmd)
    area = Context.must_area(d, workflow.area)
    :ok = Context.writable_area!(d, area)
    :ok = Context.require_level!(d, actor, area.id, :write)
    name = name!(d, area, cmd[:name])
    ctx = Context.new(d, actor)
    [first | _] = version.phases
    :ok = no_form!(d, d.scope, area.id)

    d.uow.in_area(d.scope, area.id, fn tx ->
      :ok = no_form!(d, tx, area.id)
      # read again under the lock: it may have been archived meanwhile
      {workflow, version} = workflow!(d, actor, cmd, tx, workflow.id, version.id)

      to =
        case Support.responsible(d, area.id, first.responsible) do
          {:ok, to} ->
            to

          {:error, why} ->
            Context.fail!(
              :responsible_unavailable,
              "Phase #{first.name} has nobody to do it: #{why}. No case was started"
            )
        end

      c =
        Case.start(%{
          id: Context.next_id(d, "case"),
          area: area.id,
          workflow_id: workflow.id,
          version_id: version.id,
          version: version.number,
          name: name,
          author: actor.id,
          at: Context.now(d)
        })

      {c, work, notify} = Support.open_phase(d, ctx, tx, c, first, to, actor.id)
      :ok = d.cases.save(tx, c)

      Support.emit(ctx, tx, "CaseStarted", c, %{
        workflow_id: c.workflow_id,
        version: c.version,
        phase: c.phase
      })

      result = %{
        case_id: c.id,
        work_id: work.id,
        phase: c.phase,
        version: c.version,
        notify: notify
      }

      :ok = d.idempotency.save(tx, key, result)
      result
    end)
  end

  defp no_form!(d, reader, area) do
    taking =
      Enum.find(d.forms.list(reader, %{areas: [area], states: [:published]}), fn form ->
        match?(%{destination: %{}}, d.forms.get_version(reader, form.id, form.version))
      end)

    case taking do
      nil ->
        :ok

      form ->
        Context.fail!(
          :form_takes_cases,
          "The cases of area #{area} come from the form #{form.name} (#{form.id}): " <>
            "send it with form submit"
        )
    end
  end

  # The approved version of an active workflow of an area the actor sees; the same answer for none.
  defp workflow!(d, actor, cmd) do
    found =
      case {cmd[:id], cmd[:area]} do
        {id, nil} when is_binary(id) ->
          d.workflows.get(d.scope, id)

        {nil, area} when is_binary(area) ->
          if Context.can_see_area?(d, actor, area),
            do: List.first(d.workflows.list(d.scope, %{areas: [area], states: [:active]})),
            else: Context.fail!(:area_not_found, "Area #{area} not found")

        _ ->
          Context.fail!(:invalid_input, "case-start takes id or area, one of them")
      end

    with %Workflow{state: :active} <- found,
         true <- Context.can_see_area?(d, actor, found.area),
         %WorkflowVersion{} = version <-
           WorkflowVersion.live(d.workflows.versions(d.scope, found.id)) do
      {found, version}
    else
      _ -> no_workflow!(cmd)
    end
  end

  defp workflow!(d, _actor, cmd, tx, id, version_id) do
    with %Workflow{state: :active} = workflow <- d.workflows.get(tx, id),
         %WorkflowVersion{id: ^version_id} = version <-
           WorkflowVersion.live(d.workflows.versions(tx, id)) do
      {workflow, version}
    else
      _ -> no_workflow!(cmd)
    end
  end

  defp no_workflow!(cmd),
    do:
      Context.fail!(
        :not_found,
        "#{cmd[:id] || cmd[:area]} has no approved workflow to start a case on"
      )

  defp name!(d, area, value) do
    name = String.trim(to_string(value || ""))

    cond do
      name == "" ->
        Context.fail!(:invalid_input, "name is required")

      String.length(name) > @max_name ->
        Context.fail!(:invalid_input, "name has at most #{@max_name} characters")

      true ->
        case d.forbidden.detect(name, area.policy.forbidden_data) do
          [] ->
            name

          [f | _] ->
            Context.fail!(
              :forbidden_data,
              ~s|Forbidden data (#{f.rule}): "#{f.match}". Area #{area.id} does not keep it|
            )
        end
    end
  end
end
