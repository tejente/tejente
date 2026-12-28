defmodule Tejente.Knowledge.Cases.Domain.Case do
  @moduledoc """
  A case (ADR-081): one run of a workflow, with the version it was born with. Pure.

  `open`, then `done` or `cancelled`, both final. `steps` are the phases it reached, each with its work:
  `%{phase, visit, work_id, opened_at, closed_at, closed_by, outcome, branch, approved_by, approved_at}`, and
  `was`, the earlier names of a step that an upgrade renamed (WF59).
  `phase` is that of the last step. `stalled` (`%{phase, reason, at}`) says that the next phase could not be
  given to anybody, so no work was created for it. `attachments` are `%{type, id, by, at}`.

  An open case is stuck when it is stalled or the work of its phase was closed without advancing
  (ADR-087): `stuck_phase/1` says so, for `case-resume` and `pending` alike.
  """
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Knowledge.Workflows.Domain.WorkflowVersion

  @enforce_keys [:id, :area, :workflow_id, :version_id, :version, :name, :author, :created_at]
  defstruct [
    :id,
    :area,
    :workflow_id,
    :version_id,
    :version,
    :name,
    :author,
    :created_at,
    :updated_at,
    :ended_at,
    :phase,
    :stalled,
    :reason,
    state: :open,
    steps: [],
    attachments: [],
    history: []
  ]

  @type t :: %__MODULE__{}

  @states [:open, :done, :cancelled]
  @max_attachments 100

  def states, do: @states

  @doc "A new case, `open`, with no phase yet. `attrs` carries the fields of the struct and `at`."
  def start(attrs) do
    %__MODULE__{
      id: attrs.id,
      area: attrs.area,
      workflow_id: attrs.workflow_id,
      version_id: attrs.version_id,
      version: attrs.version,
      name: attrs.name,
      author: attrs.author,
      created_at: attrs.at,
      updated_at: attrs.at,
      history: [entry(attrs.at, attrs.author, :started, %{version: attrs.version})]
    }
  end

  @doc """
  The visit of `phase` that would come next: the nth time the case reaches it. A step renamed by an upgrade
  also counts for the names it had, so no visit is numbered twice.
  """
  def next_visit(%__MODULE__{steps: steps}, phase),
    do: Enum.count(steps, &(&1.phase == phase or phase in Map.get(&1, :was, []))) + 1

  @doc "The case reaches `phase`, whose work is `work_id`."
  def open_step(%__MODULE__{} = c, phase, work_id, by, at) do
    step = %{
      phase: phase,
      visit: next_visit(c, phase),
      work_id: work_id,
      opened_at: at,
      closed_at: nil,
      closed_by: nil,
      outcome: nil,
      branch: nil,
      approved_by: nil,
      approved_at: nil
    }

    touch(
      %{c | phase: phase, steps: c.steps ++ [step]},
      at,
      entry(at, by, :phase, %{phase: phase, work_id: work_id})
    )
  end

  @doc "Whether closing `work_id` may move the case: it is open and that is the work of its phase."
  def current?(%__MODULE__{state: :open, stalled: nil, steps: steps}, work_id),
    do: match?(%{work_id: ^work_id, closed_at: nil}, List.last(steps))

  def current?(%__MODULE__{}, _work_id), do: false

  @doc """
  The phase a stuck case is resumed on, and since when it is stuck: the stalled one, else the one whose work
  was closed. A case that is final or whose work is open cannot be resumed.
  """
  @spec stuck_phase(t()) :: {:ok, String.t(), DateTime.t()} | {:error, DomainError.t()}
  def stuck_phase(%__MODULE__{state: :open, stalled: %{phase: phase, at: at}}),
    do: {:ok, phase, at}

  def stuck_phase(%__MODULE__{state: :open, phase: phase, steps: steps} = c) do
    case List.last(steps) do
      %{closed_at: %DateTime{} = at} -> {:ok, phase, at}
      _ -> error(:invalid_transition, "Case #{c.id} is not stuck: the work of #{phase} is open")
    end
  end

  def stuck_phase(%__MODULE__{} = c), do: closed(c)

  @doc "The open work of the case when a resume opened it, else nil."
  def resumed_work(%__MODULE__{state: :open, stalled: nil, steps: steps, history: history}) do
    with %{closed_at: nil, work_id: id} <- List.last(steps),
         true <- Enum.any?(history, &match?(%{kind: :resumed, detail: %{work_id: ^id}}, &1)) do
      id
    else
      _ -> nil
    end
  end

  def resumed_work(%__MODULE__{}), do: nil

  @doc "A stuck case went back to work: `work_id` is the new visit of `phase` (`open_step/5` added it)."
  def resume(%__MODULE__{} = c, phase, work_id, by, at),
    do:
      touch(
        %{c | stalled: nil},
        at,
        entry(at, by, :resumed, %{phase: phase, work_id: work_id})
      )

  @doc """
  The open case moves to `version` (WF56, WF59). The phase it is on, the stalled one in a stalled case, has to
  exist there by name; if it does not, `phase` names its equivalent, which the current step and `stalled` take.
  The steps already done keep their names. `:already_current` for a case on that version.
  """
  @spec upgrade(t(), WorkflowVersion.t(), String.t() | nil, String.t(), DateTime.t()) ::
          {:ok, t()} | :already_current | {:error, DomainError.t()}
  def upgrade(%__MODULE__{state: :open} = c, %WorkflowVersion{id: id}, _phase, _by, _at)
      when c.version_id == id,
      do: :already_current

  def upgrade(%__MODULE__{state: :open} = c, %WorkflowVersion{} = version, phase, by, at) do
    current = current_phase(c)

    with {:ok, name} <- equivalent(version, current, phase) do
      renamed =
        if name == current, do: %{}, else: %{phase_from: current, phase_to: name}

      detail = Map.merge(%{from: c.version, to: version.number}, renamed)
      c = rename(c, current, name)

      {:ok,
       touch(
         %{c | version_id: version.id, version: version.number},
         at,
         entry(at, by, :upgraded, detail)
       )}
    end
  end

  def upgrade(%__MODULE__{} = c, _version, _phase, _by, _at), do: closed(c)

  @doc "The phase an open case is on: the stalled one, else that of its last step."
  def current_phase(%__MODULE__{stalled: %{phase: phase}}), do: phase
  def current_phase(%__MODULE__{phase: phase}), do: phase

  defp equivalent(version, current, wanted) do
    named? = fn name -> Enum.any?(version.phases, &(&1.name == name)) end

    cond do
      named?.(current) and is_nil(wanted) ->
        {:ok, current}

      named?.(current) ->
        error(
          :invalid_input,
          "Phase #{current} is still in version #{version.number}: phase is only for one that is gone"
        )

      is_nil(wanted) ->
        error(
          :phase_gone,
          "Phase #{current} is not in version #{version.number}: give phase with its equivalent there"
        )

      named?.(wanted) ->
        {:ok, wanted}

      true ->
        error(:invalid_input, "Version #{version.number} has no phase #{wanted}")
    end
  end

  defp rename(c, name, name), do: c

  defp rename(%{stalled: %{} = stalled} = c, _current, name),
    do: %{c | stalled: %{stalled | phase: name}}

  defp rename(c, current, name) do
    {done, [last]} = Enum.split(c.steps, -1)
    visit = next_visit(%{c | steps: done}, name)
    was = Enum.uniq([current | Map.get(last, :was, [])])
    step = Map.merge(last, %{phase: name, visit: visit, was: was})
    %{c | phase: name, steps: done ++ [step]}
  end

  @doc "Records how the work of the current phase was closed. `facts`: `outcome`, `branch`, `by`, `approved`."
  def close_step(%__MODULE__{} = c, work_id, facts, at) do
    approval =
      if facts[:approved], do: %{approved_by: facts.by, approved_at: at}, else: %{}

    steps =
      Enum.map(c.steps, fn
        %{work_id: ^work_id} = step ->
          step
          |> Map.merge(%{
            closed_at: at,
            closed_by: facts.by,
            outcome: facts.outcome,
            branch: facts[:branch]
          })
          |> Map.merge(approval)

        step ->
          step
      end)

    c = %{c | steps: steps, updated_at: at}

    if facts[:approved],
      do: touch(c, at, entry(at, facts.by, :approved, %{phase: c.phase})),
      else: c
  end

  def finish(%__MODULE__{} = c, by, at),
    do: touch(%{c | state: :done, ended_at: at}, at, entry(at, by, :done, %{}))

  @doc "The work of the current phase was blocked and the phase has a route for it (ADR-082)."
  def block(%__MODULE__{} = c, to, reason, by, at),
    do: touch(c, at, entry(at, by, :blocked, %{phase: c.phase, to: to, reason: reason}))

  @doc "The work of the current phase passed its expected time."
  def late(%__MODULE__{} = c, by, at),
    do: touch(c, at, entry(at, by, :late, %{phase: c.phase}))

  @doc "The next phase has nobody to do it: the case stays where it is (WF17)."
  def stall(%__MODULE__{} = c, phase, reason, by, at),
    do:
      touch(
        %{c | stalled: %{phase: phase, reason: reason, at: at}},
        at,
        entry(at, by, :stalled, %{phase: phase, reason: reason})
      )

  @spec cancel(t(), String.t(), String.t(), DateTime.t()) ::
          {:ok, t()} | {:error, DomainError.t()}
  def cancel(%__MODULE__{state: :open} = c, by, reason, at),
    do:
      {:ok,
       touch(
         %{c | state: :cancelled, ended_at: at, reason: reason},
         at,
         entry(at, by, :cancelled, %{reason: reason})
       )}

  def cancel(%__MODULE__{} = c, _by, _reason, _at), do: closed(c)

  @doc """
  Hangs something from an open case; `false` when it already hung. `same` are other ids of that type that are
  the same thing: the entities merged into the one given.
  """
  @spec attach(t(), atom(), String.t(), String.t(), DateTime.t(), [String.t()]) ::
          {:ok, t(), boolean()} | {:error, DomainError.t()}
  def attach(c, type, id, by, at, same \\ [])

  def attach(%__MODULE__{state: :open} = c, type, id, by, at, same) do
    cond do
      Enum.any?(c.attachments, &(&1.type == type and &1.id in [id | same])) ->
        {:ok, c, false}

      length(c.attachments) >= @max_attachments ->
        error(:invalid_input, "At most #{@max_attachments} things hang from a case")

      true ->
        hung = %{type: type, id: id, by: by, at: at}

        {:ok,
         touch(
           %{c | attachments: c.attachments ++ [hung]},
           at,
           entry(at, by, :attached, %{type: type, id: id})
         ), true}
    end
  end

  def attach(%__MODULE__{} = c, _type, _id, _by, _at, _same), do: closed(c)

  @doc """
  Takes off an open case what hangs as `ids` of `type`: more than one when entities that hung were merged. The
  history says it once, as `shown`.
  """
  @spec detach(t(), atom(), [String.t()], String.t(), String.t(), DateTime.t()) ::
          {:ok, t()} | {:error, DomainError.t()}
  def detach(%__MODULE__{state: :open} = c, type, ids, shown, by, at) do
    left = Enum.reject(c.attachments, &(&1.type == type and &1.id in ids))

    {:ok, touch(%{c | attachments: left}, at, entry(at, by, :detached, %{type: type, id: shown}))}
  end

  def detach(%__MODULE__{} = c, _type, _ids, _shown, _by, _at), do: closed(c)

  @doc "Refuses a case that ended."
  @spec ensure_open(t()) :: :ok | {:error, DomainError.t()}
  def ensure_open(%__MODULE__{state: :open}), do: :ok
  def ensure_open(%__MODULE__{} = c), do: closed(c)

  defp closed(c), do: error(:invalid_transition, "Case #{c.id} is #{c.state}: it is final")

  defp touch(c, at, entry), do: %{c | updated_at: at, history: c.history ++ [entry]}
  defp entry(at, by, kind, detail), do: %{at: at, by: by, kind: kind, detail: detail}
  defp error(code, message), do: {:error, DomainError.new(code, message)}
end
