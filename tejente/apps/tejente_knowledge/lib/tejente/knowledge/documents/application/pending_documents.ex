defmodule Tejente.Knowledge.Documents.Application.PendingDocuments do
  @moduledoc "CU15: how many documents addressed to the actor this key has not downloaded yet."
  alias Tejente.Knowledge.Documents.Application.Access
  alias Tejente.Knowledge.Documents.Domain.Document
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, _cmd, opts \\ %{}),
    do: Context.run(fn -> count(d, actor_id, Access.key(opts)) end)

  defp count(d, actor_id, key) do
    actor = Context.resolve!(d, actor_id)
    %{pending: length(waiting(d, actor, key))}
  end

  @doc "The documents addressed to `actor` that `key` (`%{id, name}`) has not downloaded, as light rows (PF35)."
  def waiting(%Deps{} = d, actor, key),
    do: of(d, actor, key, d.documents.list_rows(d.scope, %{downloads: true}))

  @doc "Those of `documents` (whole or rows with their downloads) that are addressed to `actor` and `key` has not downloaded."
  def of(%Deps{} = d, actor, key, documents),
    do: Enum.filter(documents, &Document.pending?(&1, Access.viewer(d, actor, &1.area), key))
end
