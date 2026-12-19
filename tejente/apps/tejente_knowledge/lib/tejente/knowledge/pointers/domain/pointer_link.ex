defmodule Tejente.Knowledge.Pointers.Domain.PointerLink do
  @moduledoc """
  The link of a claim or an entity to a pointer (PT17, PT18, ADR-062): many to many, with the note that says how
  *that* claim or entity uses it (the destination is shared, the criterion is not). Pure.
  """
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @enforce_keys [:pointer_id, :from_type, :from_id, :use_note]
  defstruct [:pointer_id, :from_type, :from_id, :use_note]

  @type from_type :: :claim | :entity
  @type t :: %__MODULE__{}

  @max_note 1000

  def max_note, do: @max_note

  @doc "What an id names as the origin of a link: a claim (`claim_…`) or an entity (`entity_…`)."
  @spec from_type(term()) :: {:ok, from_type()} | {:error, DomainError.t()}
  def from_type("claim_" <> _), do: {:ok, :claim}
  def from_type("entity_" <> _), do: {:ok, :entity}

  def from_type(_),
    do: invalid("target is required: the id of a claim (claim_…) or of an entity (entity_…)")

  @spec build(String.t(), from_type(), String.t(), term()) ::
          {:ok, t()} | {:error, DomainError.t()}
  def build(pointer_id, from_type, from_id, use_note) do
    note = String.trim(to_string(use_note || ""))

    cond do
      note == "" ->
        invalid("use_note is required: how this claim or entity uses the pointer")

      String.length(note) > @max_note ->
        invalid("use_note has at most #{@max_note} characters")

      true ->
        {:ok,
         %__MODULE__{
           pointer_id: pointer_id,
           from_type: from_type,
           from_id: from_id,
           use_note: note
         }}
    end
  end

  defp invalid(message), do: {:error, DomainError.new(:invalid_input, message)}
end
