defmodule Tejente.Knowledge.Claims.Domain.Claim do
  @moduledoc """
  The smallest unit of knowledge (glossary) and its state machine.
  Pure functions: any transition not listed here is rejected with `:invalid_transition`.

  Transitions return `{:ok, claim}` or `{:error, %DomainError{}}`; suspicion
  functions never fail. Events are emitted by the use cases, not by these
  functions (see `docs/MIGRATION-NOTES.md`, A2).
  """
  alias Tejente.Knowledge.Shared.Domain.{DomainError, SuspicionCause}

  defstruct [
    :id,
    :about,
    :pointer,
    :merged_into,
    :area,
    :owner,
    :source,
    :valid_from,
    :valid_until,
    :expiry_warned_for,
    :effective_date,
    :visibility,
    :author,
    :import,
    :pending_links,
    :tags,
    version: 1,
    text: "",
    type: :fact,
    kind: :claim,
    context: [],
    scope: %{},
    state: :proposed,
    suspicion_causes: [],
    origin: :manual
  ]

  @type state ::
          :proposed
          | :active
          | :disputed
          | :suspect
          | :expired
          | :archived
          | :rejected
          | :historical
  @type claim_type :: :fact | :rule | :decision | :definition | :procedure | :pointer
  @type t :: %__MODULE__{}

  @states [:proposed, :active, :disputed, :suspect, :expired, :archived, :rejected, :historical]
  @types [:fact, :rule, :decision, :definition, :procedure, :pointer]
  @can_hold_suspicion [:active, :suspect, :disputed, :expired]

  @spec states() :: [state()]
  def states, do: @states

  # what a question is answered with when nobody asks for other states
  @answer_states [:active, :suspect, :disputed, :expired]
  @doc "The states `search` answers with by default, and the ones a claim may leave the network in (XN7)."
  @spec answer_states() :: [atom()]
  def answer_states, do: @answer_states

  @doc "Why a claim of that state is not plainly active, with no word anyone wrote; `nil` when it needs none."
  def state_mark(%{state: :disputed}), do: "disputed"

  def state_mark(%{state: :expired} = c),
    do: "expired on #{day(c.valid_until, "unknown date")}; the owner has not renewed it"

  def state_mark(%{state: :historical} = c),
    do: "historical: true as of #{day(c.effective_date, "its effective date")}, not current"

  def state_mark(_c), do: nil

  @doc "The mark of a cause of suspicion whose root the reader does not see."
  def hidden_cause_mark, do: "depends on a claim that changed"

  defp day(nil, fallback), do: fallback
  defp day(at, _fallback), do: at |> DateTime.to_date() |> Date.to_iso8601()

  @spec types() :: [claim_type()]
  def types, do: @types

  @spec publish(t(), DateTime.t(), DateTime.t() | nil) :: {:ok, t()} | {:error, DomainError.t()}
  def publish(c, at, valid_until \\ nil) do
    with :ok <- require_state(c, "publish", [:proposed]) do
      # A claim with an effective date in the past comes from a historical document (ADR-015).
      if c.effective_date && DateTime.compare(c.effective_date, at) == :lt,
        do: {:ok, %{c | state: :historical, valid_from: at, valid_until: nil}},
        else:
          {:ok, %{c | state: :active, valid_from: at, valid_until: valid_until || c.valid_until}}
    end
  end

  @spec reject(t()) :: {:ok, t()} | {:error, DomainError.t()}
  def reject(c), do: transition(c, "reject", [:proposed], &%{&1 | state: :rejected})

  @doc "The owner confirms the claim is still true: back to active, own causes cleared."
  @spec renew(t(), DateTime.t() | nil) :: {:ok, t()} | {:error, DomainError.t()}
  def renew(c, valid_until \\ nil),
    do:
      transition(
        c,
        "renew",
        [:active, :suspect, :expired],
        &%{&1 | state: :active, suspicion_causes: [], valid_until: valid_until}
      )

  @spec archive(t(), String.t() | nil) :: {:ok, t()} | {:error, DomainError.t()}
  def archive(c, merged_into \\ nil),
    do:
      transition(
        c,
        "archive",
        [:active, :suspect, :expired, :disputed],
        &%{&1 | state: :archived, merged_into: merged_into}
      )

  @doc """
  An archive is undone (DE21): the state is recomputed. Disputed while a dispute of it is still open, expired
  if it was expired, else what its causes say. A merged claim and an absorbed change never come back.
  """
  @spec unarchive(t(), state(), boolean()) :: {:ok, t()} | {:error, DomainError.t()}
  def unarchive(%__MODULE__{merged_into: nil} = c, previous, disputed?) do
    transition(c, "undo archive", [:archived], fn c ->
      state =
        cond do
          disputed? -> :disputed
          previous == :expired -> :expired
          true -> settle(c.suspicion_causes)
        end

      %{c | state: state}
    end)
  end

  def unarchive(c, _previous, _disputed?),
    do: {:error, DomainError.new(:invalid_transition, "Claim #{c.id} was merged")}

  @doc "A rejection is undone (DE25): the proposal waits for its owner again."
  @spec unreject(t()) :: {:ok, t()} | {:error, DomainError.t()}
  def unreject(c),
    do: transition(c, "undo rejection", [:rejected], &%{&1 | state: :proposed})

  @spec expire(t()) :: {:ok, t()} | {:error, DomainError.t()}
  def expire(c), do: transition(c, "expire", [:active, :suspect], &%{&1 | state: :expired})

  @spec open_dispute(t()) :: {:ok, t()} | {:error, DomainError.t()}
  def open_dispute(c),
    do: transition(c, "dispute", [:active, :suspect, :expired], &%{&1 | state: :disputed})

  @doc "Dismissed dispute: back to the previous state, recomputed from current causes."
  @spec resolve_dispute(t(), state()) :: {:ok, t()} | {:error, DomainError.t()}
  def resolve_dispute(c, previous) do
    transition(c, "resolve dispute", [:disputed], fn c ->
      %{c | state: if(previous == :expired, do: :expired, else: settle(c.suspicion_causes))}
    end)
  end

  @doc "A change was approved: `target` gets a new version with the candidate's content."
  @spec apply_change(t(), t(), DateTime.t(), DateTime.t() | nil) ::
          {:ok, t()} | {:error, DomainError.t()}
  def apply_change(target, candidate, at, valid_until \\ nil) do
    with :ok <- require_state(target, "change", [:active, :suspect, :expired]),
         :ok <- require_state(candidate, "approve change", [:proposed]) do
      {:ok,
       %{
         target
         | version: target.version + 1,
           text: candidate.text,
           type: candidate.type,
           scope: candidate.scope,
           source: candidate.source,
           valid_from: at,
           valid_until: valid_until || candidate.valid_until,
           state: :active,
           suspicion_causes: []
       }}
    end
  end

  @doc """
  A move was approved: the claim changes house (request 11). Its id, text, source, validity, state
  and suspicion causes stay; the area, the owner and the version change, so the history shows it.
  Only a standing claim moves, and not to the area it is in.
  """
  @spec move(t(), String.t(), String.t()) :: {:ok, t()} | {:error, DomainError.t()}
  def move(%__MODULE__{area: area} = c, area, _owner),
    do: {:error, DomainError.new(:invalid_input, "Claim #{c.id} is already in area #{area}")}

  def move(c, area, owner),
    do:
      transition(
        c,
        "move",
        [:active, :suspect, :expired],
        &%{&1 | area: area, owner: owner, version: &1.version + 1}
      )

  @doc "The change candidate is consumed by the new version."
  @spec absorb(t(), String.t()) :: {:ok, t()} | {:error, DomainError.t()}
  def absorb(candidate, into),
    do: transition(candidate, "absorb", [:proposed], &%{&1 | state: :archived, merged_into: into})

  @doc "The claim a pending link points to: a bare id, or the `to` of a typed one."
  @spec pending_target(String.t() | map()) :: String.t() | nil
  def pending_target(%{to: to}), do: to
  def pending_target(to) when is_binary(to), do: to
  def pending_target(_other), do: nil

  @doc "A pending link as `%{to, type}` (a bare id is `depends_on`) with whatever else it carries."
  @spec pending_link(String.t() | map()) :: map()
  def pending_link(%{to: _to, type: _type} = link), do: link
  def pending_link(to) when is_binary(to), do: %{to: to, type: :depends_on}

  @doc "Idempotent: the same cause twice changes nothing."
  @spec add_suspicion(t(), SuspicionCause.t()) :: t()
  def add_suspicion(c, cause) do
    if c.state not in @can_hold_suspicion or
         Enum.any?(c.suspicion_causes, &SuspicionCause.same?(&1, cause)),
       do: c,
       else: %{
         c
         | suspicion_causes: c.suspicion_causes ++ [cause],
           state: if(c.state == :active, do: :suspect, else: c.state)
       }
  end

  @doc "Removes only the matching causes. Back to active only when none is left (invariant 9)."
  @spec clear_suspicion(t(), SuspicionCause.matcher()) :: t()
  def clear_suspicion(c, match) do
    if Enum.any?(c.suspicion_causes, match) do
      causes = Enum.reject(c.suspicion_causes, match)

      %{
        c
        | suspicion_causes: causes,
          state: if(c.state == :suspect and causes == [], do: :active, else: c.state)
      }
    else
      c
    end
  end

  defp settle([]), do: :active
  defp settle(_causes), do: :suspect

  defp transition(c, action, from, fun) do
    with :ok <- require_state(c, action, from), do: {:ok, fun.(c)}
  end

  defp require_state(c, action, from) do
    if c.state in from,
      do: :ok,
      else:
        {:error,
         DomainError.new(
           :invalid_transition,
           ~s(Cannot #{action} claim #{c.id} in state "#{c.state}")
         )}
  end
end
