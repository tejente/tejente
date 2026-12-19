defmodule Tejente.Knowledge.Pointers.Domain.Pointer do
  @moduledoc """
  A pointer (PT2, PT3, ADR-061): an arrow from an area to an entity (its `destination`) that says what lives there
  and for which questions it serves. The instructions an agent follows to get there are not here but in its
  `PointerRevision`s. Pure.

  States: `proposed` (born so: only its author and who can approve see it) → `active` (approved) or `rejected` (with
  the reason of the owner); an `active` one may later be `retired`,
  with a reason, and never comes back (PT23). The owner is the owner of the area,
  read when it is shown, never stored. `name` and `description` are edited directly, with a history; what changes the
  instructions is a new revision.

  Health (PT29, PT30): an `active` pointer is `ok`, `broken` (someone who writes in the area said so, with a
  reason) or `stale` (not verified for more than the network's freshness days, counted from the last verification
  or, without one, from its approval). `health_at/3` says which at a moment; `health` is what the last
  verification or the health process recorded. `episode` is the open problem, if any: what it is, since when, when
  the owner was told and the gap it opened.

  `history` entries are `%{at, by, kind, detail, reason}` with kind `proposed`, `approved`, `rejected`, `edited`,
  `revised`, `revision_approved`, `revision_rejected`, `linked`, `unlinked`, `retired`, `verified`,
  `marked_broken`, `marked_stale`, `migrated` or `migrated_claim`. A detail carries ids and the names and values of `name` and
  `description`, never an instruction.
  """
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @enforce_keys [:id, :area, :name, :description, :destination, :proposer, :created_at]
  defstruct [
    :id,
    :area,
    :name,
    :description,
    :destination,
    :proposer,
    :created_at,
    :updated_at,
    :decided_by,
    :decided_at,
    :reason,
    :last_verified_at,
    :health,
    :verified_by,
    :broken_reason,
    :broken_at,
    :episode,
    state: :proposed,
    history: []
  ]

  @type t :: %__MODULE__{}

  @states [:proposed, :active, :retired, :rejected]
  @max_name 200
  @max_description 1000
  @max_reason 1000

  def states, do: @states
  def max_name, do: @max_name
  def max_description, do: @max_description

  @doc "A new pointer, `proposed`, with its first history entry. `attrs`: `id`, `area`, `name`, `description`, `destination`, `by`, `at`."
  @spec propose(map()) :: {:ok, t()} | {:error, DomainError.t()}
  def propose(attrs) do
    with {:ok, name} <- name(attrs[:name]),
         {:ok, description} <- description(attrs[:description]),
         {:ok, destination} <- destination(attrs[:destination]) do
      {:ok,
       %__MODULE__{
         id: attrs.id,
         area: attrs.area,
         name: name,
         description: description,
         destination: destination,
         proposer: attrs.by,
         created_at: attrs.at,
         updated_at: attrs.at,
         history: [entry(attrs.at, attrs.by, :proposed, %{destination: destination}, nil)]
       }}
    end
  end

  @doc "Whether everybody who sees the area and the destination knows of it: only an `active` pointer is public."
  @spec public?(t()) :: boolean()
  def public?(%__MODULE__{state: state}), do: state == :active

  @doc """
  Edits `name` and/or `description` directly (PT3): `changes` may carry either; `ctx`: `by`, `at`. Returns the
  pointer and what changed (nothing changed, nothing written), with one history entry. Only a `proposed` or an
  `active` pointer is edited.
  """
  @spec edit(t(), map(), map()) :: {:ok, {t(), [atom()]}} | {:error, DomainError.t()}
  def edit(%__MODULE__{state: state} = pointer, changes, %{by: by, at: at})
      when state in [:proposed, :active] do
    with {:ok, name} <- name(Map.get(changes, :name, pointer.name)),
         {:ok, description} <- description(Map.get(changes, :description, pointer.description)) do
      updated = %{pointer | name: name, description: description}
      changed = for f <- [:name, :description], Map.get(pointer, f) != Map.get(updated, f), do: f

      if changed == [] do
        {:ok, {pointer, []}}
      else
        diff = Map.new(changed, &{&1, %{from: Map.get(pointer, &1), to: Map.get(updated, &1)}})
        detail = %{fields: changed, changes: diff}

        {:ok,
         {%{
            updated
            | updated_at: at,
              history: pointer.history ++ [entry(at, by, :edited, detail, nil)]
          }, changed}}
      end
    end
  end

  def edit(%__MODULE__{} = pointer, _changes, _ctx) do
    {:error,
     DomainError.new(
       :invalid_transition,
       "Pointer #{pointer.id} is #{pointer.state}: only a proposed or an active pointer is edited"
     )}
  end

  @doc "The owner approves a proposed pointer: it is `active`."
  @spec approve(t(), String.t(), DateTime.t()) :: {:ok, t()} | {:error, DomainError.t()}
  def approve(%__MODULE__{state: :proposed} = pointer, by, at) do
    {:ok,
     %{
       pointer
       | state: :active,
         decided_by: by,
         decided_at: at,
         updated_at: at,
         history: pointer.history ++ [entry(at, by, :approved, %{}, nil)]
     }}
  end

  def approve(%__MODULE__{} = pointer, _by, _at), do: not_proposed(pointer)

  @doc "The owner rejects a proposed pointer; the reason is required."
  @spec reject(t(), String.t(), DateTime.t(), String.t() | nil) ::
          {:ok, t()} | {:error, DomainError.t()}
  def reject(%__MODULE__{state: :proposed} = pointer, by, at, reason) do
    if blank?(reason) do
      {:error, DomainError.new(:reason_required, ~s("reject" requires a reason))}
    else
      reason = String.trim(reason)

      {:ok,
       %{
         pointer
         | state: :rejected,
           decided_by: by,
           decided_at: at,
           updated_at: at,
           reason: reason,
           history: pointer.history ++ [entry(at, by, :rejected, %{}, reason)]
       }}
    end
  end

  def reject(%__MODULE__{} = pointer, _by, _at, _reason), do: not_proposed(pointer)

  @doc """
  The owner retires an active pointer; the reason is required and it cannot be undone. `unlinked` is what hung on
  it (`%{type, id}`), which the history keeps (PT23).
  """
  @spec retire(t(), String.t(), DateTime.t(), String.t() | nil, [map()]) ::
          {:ok, t()} | {:error, DomainError.t()}
  def retire(%__MODULE__{state: :active} = pointer, by, at, reason, unlinked) do
    text = String.trim(to_string(reason || ""))

    cond do
      text == "" ->
        {:error, DomainError.new(:reason_required, "retire requires a reason")}

      String.length(text) > @max_reason ->
        invalid("reason has at most #{@max_reason} characters")

      true ->
        {:ok,
         %{
           pointer
           | state: :retired,
             updated_at: at,
             reason: text,
             history: pointer.history ++ [entry(at, by, :retired, %{unlinked: unlinked}, text)]
         }}
    end
  end

  def retire(%__MODULE__{} = pointer, _by, _at, _reason, _unlinked) do
    {:error,
     DomainError.new(
       :invalid_transition,
       "Pointer #{pointer.id} is #{pointer.state}: only an active pointer is retired"
     )}
  end

  @doc """
  The destination of the pointer was deleted (SPRINT-027): it is `retired`, whatever it was, and keeps nothing
  but the tombstone: its id and area, who and when. Name, description, destination, reasons, health and history
  go, since any of them may carry the data of what was deleted.
  """
  @spec bury(t(), String.t(), DateTime.t()) :: t()
  def bury(%__MODULE__{} = pointer, by, at) do
    %__MODULE__{
      id: pointer.id,
      area: pointer.area,
      name: "",
      description: "",
      destination: "",
      proposer: by,
      created_at: at,
      updated_at: at,
      state: :retired,
      reason: "destination deleted",
      history: [entry(at, by, :retired, %{unlinked: []}, "destination deleted")]
    }
  end

  # ── health ──────────────────────────────────────────────────────────────────────────────────

  @doc """
  The health of an active pointer at `now` when it goes stale after `days` without a verification: `:broken`,
  `:stale` or `:ok`; `nil` for one that is not active (PT30).
  """
  @spec health_at(t(), DateTime.t(), pos_integer()) :: :ok | :broken | :stale | nil
  def health_at(%__MODULE__{state: :active, health: :broken}, _now, _days), do: :broken

  def health_at(%__MODULE__{state: :active} = pointer, now, days) do
    if DateTime.diff(now, fresh_since(pointer)) > days * 86_400, do: :stale, else: :ok
  end

  def health_at(%__MODULE__{}, _now, _days), do: nil

  @doc "When the freshness of the pointer is counted from: the last verification, or else its approval."
  @spec fresh_since(t()) :: DateTime.t()
  def fresh_since(%__MODULE__{} = p), do: p.last_verified_at || p.decided_at || p.created_at

  @doc """
  Someone checked that the pointer resolves (PT29): it is `ok` from now, not broken any more, and whatever was
  open about it is closed (the caller closes the gap of the episode before).
  """
  @spec verify(t(), String.t(), DateTime.t()) :: {:ok, t()} | {:error, DomainError.t()}
  def verify(%__MODULE__{state: :active} = pointer, by, at) do
    {:ok,
     %{
       pointer
       | health: :ok,
         last_verified_at: at,
         verified_by: by,
         broken_reason: nil,
         broken_at: nil,
         episode: nil,
         updated_at: at,
         history: pointer.history ++ [entry(at, by, :verified, %{}, nil)]
     }}
  end

  def verify(%__MODULE__{} = pointer, _by, _at), do: not_checked(pointer)

  @doc """
  The pointer does not resolve (PT29): a reason is required. Marking a broken one again changes who, when and why
  and goes on with the same episode (the owner is not told twice).
  """
  @spec mark_broken(t(), String.t(), DateTime.t(), String.t() | nil) ::
          {:ok, t()} | {:error, DomainError.t()}
  def mark_broken(%__MODULE__{state: :active} = pointer, by, at, reason) do
    text = String.trim(to_string(reason || ""))

    cond do
      text == "" ->
        {:error, DomainError.new(:reason_required, "marking a pointer broken requires a reason")}

      String.length(text) > @max_reason ->
        invalid("reason has at most #{@max_reason} characters")

      true ->
        {:ok,
         %{
           pointer
           | health: :broken,
             verified_by: by,
             broken_reason: text,
             broken_at: at,
             episode: broken_episode(pointer.episode, at),
             updated_at: at,
             history: pointer.history ++ [entry(at, by, :marked_broken, %{}, text)]
         }}
    end
  end

  def mark_broken(%__MODULE__{} = pointer, _by, _at, _reason), do: not_checked(pointer)

  @doc "The health process found it stale (PT30): a new episode, unless one of its staleness is already open."
  @spec mark_stale(t(), String.t(), DateTime.t()) :: t()
  def mark_stale(%__MODULE__{episode: %{kind: :stale}} = pointer, _by, _at), do: pointer

  def mark_stale(%__MODULE__{state: :active} = pointer, by, at) do
    %{
      pointer
      | health: :stale,
        episode: %{kind: :stale, since: at, notified_at: nil, gap_id: nil},
        updated_at: at,
        history: pointer.history ++ [entry(at, by, :marked_stale, %{}, nil)]
    }
  end

  @doc "A stale pointer that is fresh again (the network gave it more days): the episode is over."
  @spec freshen(t()) :: t()
  def freshen(%__MODULE__{health: :stale} = pointer), do: %{pointer | health: :ok, episode: nil}

  @doc "The owner was told about the open episode."
  @spec notified(t(), DateTime.t()) :: t()
  def notified(%__MODULE__{episode: %{} = episode} = pointer, at),
    do: %{pointer | episode: %{episode | notified_at: at}}

  @doc "The open episode opened a gap."
  @spec gap_opened(t(), String.t()) :: t()
  def gap_opened(%__MODULE__{episode: %{} = episode} = pointer, gap_id),
    do: %{pointer | episode: %{episode | gap_id: gap_id}}

  defp broken_episode(%{kind: :broken} = episode, _at), do: episode

  # A gap a staleness opened stays the gap of what follows: never two for the same pointer.
  defp broken_episode(previous, at),
    do: %{kind: :broken, since: at, notified_at: nil, gap_id: previous && previous.gap_id}

  defp not_checked(pointer) do
    {:error,
     DomainError.new(
       :invalid_transition,
       "Pointer #{pointer.id} is #{pointer.state}: only an active pointer is verified"
     )}
  end

  @doc """
  One more history entry (`revised`, `revision_approved`, `revision_rejected`) that says what happened, by whom and
  when. `detail` carries ids, never the text of an instruction.
  """
  @spec record(t(), atom(), map(), map()) :: t()
  def record(%__MODULE__{} = pointer, kind, detail, %{by: by, at: at} = ctx) do
    %{
      pointer
      | updated_at: at,
        history: pointer.history ++ [entry(at, by, kind, detail, ctx[:reason])]
    }
  end

  @doc "The history entries that tell of a change of instructions that is not public yet: only who reviews them see these."
  @spec private_kind?(atom()) :: boolean()
  def private_kind?(kind), do: kind in [:revised, :revision_rejected]

  # ── fields ─────────────────────────────────────────────────────────────────────────────────

  defp name(value), do: required_text(value, "name", @max_name)
  defp description(value), do: required_text(value, "description", @max_description)

  defp destination(value) when is_binary(value) do
    if String.trim(value) == "",
      do: invalid("destination is required: the id of an entity, entity_…"),
      else: {:ok, String.trim(value)}
  end

  defp destination(_value), do: invalid("destination is required: the id of an entity, entity_…")

  defp required_text(value, field, max) do
    text = String.trim(to_string(value || ""))

    cond do
      text == "" -> invalid("#{field} is required")
      String.length(text) > max -> invalid("#{field} has at most #{max} characters")
      true -> {:ok, text}
    end
  end

  defp not_proposed(pointer) do
    {:error,
     DomainError.new(
       :invalid_transition,
       "Pointer #{pointer.id} is #{pointer.state}, not proposed"
     )}
  end

  defp entry(at, by, kind, detail, reason),
    do: %{at: at, by: by, kind: kind, detail: detail, reason: reason}

  defp invalid(message), do: {:error, DomainError.new(:invalid_input, message)}

  defp blank?(text), do: String.trim(to_string(text || "")) == ""

  @doc "The longest reason accepted."
  def max_reason, do: @max_reason
end
