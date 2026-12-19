defmodule Tejente.Knowledge.Entities.Domain.EntityLink do
  @moduledoc """
  What an entity hangs on (SPRINT-022): a claim, a work or a gap, named by its id. The id carries its kind as a
  prefix (`claim_…`, `work_…`, `gap_…`). A link is the pair `{type, target_id}` of one entity; the same pair is
  one link. Pure.
  """
  @types [:claim, :work, :gap]
  @prefixes %{"claim" => :claim, "work" => :work, "gap" => :gap}

  @type t :: %{type: :claim | :work | :gap, target_id: String.t()}

  def types, do: @types

  @doc "The kind of an id, or nil when it is none of the three."
  @spec type_of(term()) :: :claim | :work | :gap | nil
  def type_of(id) when is_binary(id) do
    case String.split(id, "_", parts: 2) do
      [prefix, rest] when rest != "" -> Map.get(@prefixes, prefix)
      _ -> nil
    end
  end

  def type_of(_id), do: nil

  @doc "The link to `target_id`, or an error saying which ids are accepted."
  @spec build(term()) :: {:ok, t()} | {:error, String.t()}
  def build(target_id) do
    case type_of(target_id) do
      nil ->
        {:error, "target must be the id of a claim, a work or a gap (claim_…, work_…, gap_…)"}

      type ->
        {:ok, %{type: type, target_id: target_id}}
    end
  end

  @doc "The union of two lists of links without repeats, the first ones first."
  @spec union([t()], [t()]) :: [t()]
  def union(first, second), do: Enum.uniq(first ++ second)
end
