defmodule Tejente.Knowledge.Work.Domain.Work do
  @moduledoc """
  A piece of work (request 17, WK1–WK3): something somebody has to do, not something that is true. It
  lives in one area, has a title, a description and an acceptance criterion, a priority and an optional due
  date, people and agents assigned, links to what it is about, and a history of every change. Pure.

  States: `open ⇄ in_progress ⇄ blocked`, and it ends as `done`, `rejected` or `obsolete`, which are
  final. Blocking and closing need a reason. Reopening is a new work linked to the old one.

  `links` are `%{type, id}` with type `:claim`, `:document`, `:gap` or `:work`. `history` entries are
  `%{at, by, kind, detail, reason}`.
  """
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @enforce_keys [:id, :area, :title, :author, :created_at]
  defstruct [
    :id,
    :area,
    :title,
    :description,
    :acceptance,
    :due_at,
    :author,
    :created_at,
    :updated_at,
    :closed_at,
    :result,
    :overdue_notified_at,
    priority: :normal,
    state: :open,
    assignees: [],
    links: [],
    history: []
  ]

  @type t :: %__MODULE__{}

  @priorities [:low, :normal, :high, :urgent]
  @standing [:open, :in_progress, :blocked]
  @closed [:done, :rejected, :obsolete]
  @moves %{open: [:in_progress], in_progress: [:open, :blocked], blocked: [:in_progress]}
  @link_types [:claim, :document, :gap, :work]

  def priorities, do: @priorities
  def states, do: @standing ++ @closed
  def standing, do: @standing
  def closed, do: @closed
  def link_types, do: @link_types

  @doc "A new work, `open`, with its first history entry."
  @spec create(map()) :: t()
  def create(attrs) do
    now = attrs.at

    %__MODULE__{
      id: attrs.id,
      area: attrs.area,
      title: attrs.title,
      description: attrs[:description],
      acceptance: attrs[:acceptance],
      priority: attrs[:priority] || :normal,
      due_at: attrs[:due_at],
      author: attrs.author,
      created_at: now,
      updated_at: now,
      assignees: Enum.map(attrs[:assignees] || [], &%{id: &1, at: now, by: attrs.author}),
      links: attrs[:links] || [],
      history:
        [entry(now, attrs.author, :created, %{priority: attrs[:priority] || :normal}, nil)] ++
          assigned_entry(attrs[:assignees] || [], attrs.author, now)
    }
  end

  defp assigned_entry([], _by, _at), do: []
  defp assigned_entry(ids, by, at), do: [entry(at, by, :assigned, %{to: ids}, nil)]

  @spec open?(t()) :: boolean()
  def open?(%__MODULE__{state: state}), do: state in @standing

  @spec assignee?(t(), String.t()) :: boolean()
  def assignee?(%__MODULE__{assignees: assignees}, id), do: Enum.any?(assignees, &(&1.id == id))

  @doc "Moves to another standing state (`start`, `block`, back to `open`). Closing is `close/5`."
  @spec move(t(), atom(), String.t(), DateTime.t(), String.t() | nil) ::
          {:ok, t()} | {:error, DomainError.t()}
  def move(%__MODULE__{state: from} = work, to, by, at, reason) do
    cond do
      from in @closed ->
        {:error, DomainError.new(:invalid_transition, "Work #{work.id} is #{from}: it is final")}

      to not in Map.get(@moves, from, []) ->
        {:error, DomainError.new(:invalid_transition, ~s(Cannot go from "#{from}" to "#{to}"))}

      to == :blocked and blank?(reason) ->
        {:error, DomainError.new(:reason_required, "Blocking a work needs a reason")}

      true ->
        {:ok,
         touch(%{work | state: to}, at, entry(at, by, :state, %{from: from, to: to}, reason))}
    end
  end

  @doc "Closes it as `done`, `rejected` or `obsolete`, always with a reason."
  @spec close(t(), atom(), String.t(), String.t(), DateTime.t(), map()) ::
          {:ok, t()} | {:error, DomainError.t()}
  def close(%__MODULE__{state: from} = work, outcome, reason, by, at, extra \\ %{}) do
    cond do
      from in @closed ->
        {:error, DomainError.new(:invalid_transition, "Work #{work.id} is already #{from}")}

      outcome not in @closed ->
        {:error, DomainError.new(:invalid_input, "outcome is done, rejected or obsolete")}

      blank?(reason) ->
        {:error, DomainError.new(:reason_required, "Closing a work needs a reason")}

      true ->
        result = Map.merge(%{outcome: outcome, reason: String.trim(reason)}, extra)

        {:ok,
         touch(
           %{work | state: outcome, closed_at: at, result: result},
           at,
           entry(at, by, :state, %{from: from, to: outcome}, reason)
         )}
    end
  end

  @doc "Whether it is open, past its due date and nobody was told yet (WK11)."
  @spec overdue?(t(), DateTime.t()) :: boolean()
  def overdue?(%__MODULE__{} = work, now),
    do:
      open?(work) and not is_nil(work.due_at) and is_nil(work.overdue_notified_at) and
        DateTime.compare(work.due_at, now) != :gt

  @doc "Notes that the assignees and the owner were told it is overdue."
  @spec notified_overdue(t(), DateTime.t()) :: t()
  def notified_overdue(%__MODULE__{} = work, at), do: %{work | overdue_notified_at: at}

  @doc "Adds assignees; returns the work and who is new (nobody twice)."
  @spec assign(t(), [String.t()], String.t(), DateTime.t()) :: {t(), [String.t()]}
  def assign(%__MODULE__{} = work, ids, by, at) do
    added = ids |> Enum.uniq() |> Enum.reject(&assignee?(work, &1))

    if added == [] do
      {work, []}
    else
      new = Enum.map(added, &%{id: &1, at: at, by: by})

      {touch(
         %{work | assignees: work.assignees ++ new},
         at,
         entry(at, by, :assigned, %{to: added}, nil)
       ), added}
    end
  end

  @doc "Removes assignees; the history says who had it."
  @spec unassign(t(), [String.t()], String.t(), DateTime.t()) :: {t(), [String.t()]}
  def unassign(%__MODULE__{} = work, ids, by, at) do
    removed = Enum.filter(Enum.uniq(ids), &assignee?(work, &1))

    if removed == [] do
      {work, []}
    else
      kept = Enum.reject(work.assignees, &(&1.id in removed))

      {touch(%{work | assignees: kept}, at, entry(at, by, :unassigned, %{from: removed}, nil)),
       removed}
    end
  end

  @doc "Changes title, description, acceptance, priority and due date; one history entry names what."
  @spec edit(t(), map(), String.t(), DateTime.t()) :: {t(), [atom()]}
  def edit(%__MODULE__{} = work, changes, by, at) do
    fields = [:title, :description, :acceptance, :priority, :due_at]

    changed =
      for f <- fields, Map.has_key?(changes, f), Map.get(work, f) != Map.get(changes, f), do: f

    if changed == [] do
      {work, []}
    else
      updated = Enum.reduce(changed, work, &Map.put(&2, &1, Map.fetch!(changes, &1)))
      # a new due date is a new chance to be late
      updated = if :due_at in changed, do: %{updated | overdue_notified_at: nil}, else: updated
      {touch(updated, at, entry(at, by, :edited, %{fields: changed}, nil)), changed}
    end
  end

  @doc "Adds and removes links (nobody twice)."
  @spec relink(t(), [map()], [map()], String.t(), DateTime.t()) :: {t(), boolean()}
  def relink(%__MODULE__{links: links} = work, add, remove, by, at) do
    updated = Enum.uniq((links -- remove) ++ add)

    if updated == links,
      do: {work, false},
      else:
        {touch(
           %{work | links: updated},
           at,
           entry(at, by, :linked, %{add: add, remove: remove}, nil)
         ), true}
  end

  defp touch(work, at, entry), do: %{work | updated_at: at, history: work.history ++ [entry]}

  defp entry(at, by, kind, detail, reason),
    do: %{at: at, by: by, kind: kind, detail: detail, reason: reason}

  defp blank?(text), do: String.trim(to_string(text || "")) == ""
end
