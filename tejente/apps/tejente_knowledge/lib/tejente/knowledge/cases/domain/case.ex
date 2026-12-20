defmodule Tejente.Knowledge.Cases.Domain.Case do
  @moduledoc """
  A case (ADR-081): one run of a workflow, with the version it was born with. Pure.

  `open`, then `done` or `cancelled`, both final. `steps` are the phases it reached, each with its work:
  `%{phase, visit, work_id, opened_at, closed_at, closed_by, outcome, branch, approved_by, approved_at}`.
  `phase` is that of the last step. `stalled` (`%{phase, reason, at}`) says that the next phase could not be
  given to anybody, so no work was created for it. `attachments` are `%{type, id, by, at}`.

  An open case is stuck when it is stalled or the work of its phase was closed without advancing
  (ADR-087): `stuck_phase/1` says so, for `case-resume` and `pending` alike.
  """
  alias Tejente.Knowledge.Shared.Domain.DomainError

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

  @doc "The visit of `phase` that would come next: the nth time the case reaches it."
  def next_visit(%__MODULE__{steps: steps}, phase),
    do: Enum.count(steps, &(&1.phase == phase)) + 1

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

  @doc "Hangs something from an open case; `false` when it already hung."
  @spec attach(t(), atom(), String.t(), String.t(), DateTime.t()) ::
          {:ok, t(), boolean()} | {:error, DomainError.t()}
  def attach(%__MODULE__{state: :open} = c, type, id, by, at) do
    cond do
      Enum.any?(c.attachments, &(&1.type == type and &1.id == id)) ->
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

  def attach(%__MODULE__{} = c, _type, _id, _by, _at), do: closed(c)

  defp closed(c), do: error(:invalid_transition, "Case #{c.id} is #{c.state}: it is final")

  defp touch(c, at, entry), do: %{c | updated_at: at, history: c.history ++ [entry]}
  defp entry(at, by, kind, detail), do: %{at: at, by: by, kind: kind, detail: detail}
  defp error(code, message), do: {:error, DomainError.new(code, message)}
end
