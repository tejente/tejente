defmodule Tejente.Knowledge.Pointers.Application.Indexing do
  @moduledoc """
  The vector of a pointer (SPRINT-027, ADR-064): `name` and `description` of an `active` pointer in the vector
  index with `kind: :pointer` and the area of the pointer, so that a claim being proposed finds it by meaning.
  The embedding is computed outside any transaction, is metered as `embed_pointer` (ADR-048) and a failure
  undoes nothing: `pointer_health` computes the missing ones.
  """
  alias Tejente.Knowledge.Pointers.Domain.Pointer
  alias Tejente.Knowledge.Shared.Application.Deps
  alias Tejente.Knowledge.Shared.Domain.Scope

  @operation "embed_pointer"

  @doc "Indexes what the pointer says now. `:ok` also when there is nothing to index; never raises."
  @spec refresh(Deps.t(), String.t()) :: :ok | :failed
  def refresh(%Deps{} = d, id) do
    case d.pointers.get(d.scope, id) do
      %Pointer{state: :active} = pointer -> index(d, pointer)
      _ -> :ok
    end
  rescue
    _ -> failed(id)
  catch
    _, _ -> failed(id)
  end

  @doc "Indexes the active pointers that have no vector (approved before, or whose embedding failed)."
  @spec backfill(Deps.t(), [Pointer.t()]) :: :ok
  def backfill(%Deps{} = d, pointers) do
    ids = Enum.map(pointers, & &1.id)
    for id <- ids -- d.vectors.indexed(d.scope, ids), do: refresh(d, id)
    :ok
  end

  defp index(d, pointer) do
    text = text(pointer)

    case d.embedder.embed(metered(d.scope, pointer), [text], :document) do
      {:ok, [vector]} -> store(d, pointer, text, vector)
      {:error, _} -> failed(pointer.id)
    end
  end

  # Read again under the lock: whoever edited or retired it meanwhile has the last word.
  defp store(d, pointer, text, vector) do
    d.uow.in_area(d.scope, pointer.area, fn tx ->
      with %Pointer{state: :active} = current <- d.pointers.get(tx, pointer.id),
           true <- text(current) == text do
        d.vectors.upsert(tx, current.id, vector, %{
          kind: :pointer,
          area: current.area,
          model: d.embedder.model(d.scope)
        })
      else
        _ -> :ok
      end
    end)

    :ok
  end

  defp text(pointer), do: pointer.name <> "\n" <> pointer.description

  defp metered(scope, pointer) do
    caller = Map.merge(Scope.caller(scope), %{operation: @operation, area: pointer.area})
    %{scope | caller: caller}
  end

  # An event and not the reason, which may carry the text that was sent.
  defp failed(id) do
    :telemetry.execute([:knowledge, :pointers, :index_error], %{count: 1}, %{pointer_id: id})
    :failed
  end
end
