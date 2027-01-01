defmodule Tejente.Knowledge.Imports.Application.Reindex do
  @moduledoc """
  Rebuilds what an import does not bring, once the network is active (NI12): first the word index, which needs no
  model, and then the vectors. While it does, `search` and `whoami` say so. Safe to run again. Without AI the
  search by words works and the vectors stay to be computed.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.AiStopped
  alias Tejente.Knowledge.Shared.Domain.DomainError

  # what is searched: published and not withdrawn
  @indexed [:active, :suspect, :disputed, :expired, :historical]
  @at_once 50

  @doc "`renew` is called between batches (`fn -> :ok | :lost | :deleted end`)."
  @spec run(Deps.t(), (-> :ok | :lost | :deleted)) ::
          :ok | :lost | :deleted | {:error, :no_model}
  def run(%Deps{} = d, renew \\ fn -> :ok end) do
    ids = d.claims.ids(d.scope, @indexed)

    with :ok <- d.import_data.set_indexing(d.scope, "words"),
         :ok <- batches(ids, renew, &words(d, &1)),
         :ok <- d.import_data.set_indexing(d.scope, "meaning"),
         :ok <- meaning(d, ids, renew) do
      d.import_data.set_indexing(d.scope, nil)
    end
  end

  defp batches(items, renew, fun) do
    items
    |> Stream.chunk_every(@at_once)
    |> Enum.reduce_while(:ok, fn chunk, :ok ->
      with :ok <- renew.(), :ok <- fun.(chunk) do
        {:cont, :ok}
      else
        other -> {:halt, other}
      end
    end)
  end

  defp words(d, ids) do
    Enum.each(d.claims.get_many(d.scope, ids), fn claim ->
      d.uow.in_area(d.scope, claim.area, fn tx ->
        d.lexical.upsert(tx, claim.id, claim.text, meta(claim))
      end)
    end)
  end

  defp meta(claim),
    do: %{area: claim.area, kind: claim.kind, type: claim.type, claim_id: claim.id, origin: :text}

  defp meaning(d, ids, renew) do
    with :ok <- batches(ids, renew, &claims(d, &1)),
         :ok <- batches(fragments(d), renew, &fragment_vectors(d, &1)),
         :ok <- batches(gaps(d), renew, &gap_vectors(d, &1)) do
      batches(subscriptions(d), renew, &subscription_vectors(d, &1))
    end
  rescue
    error in DomainError ->
      if AiStopped.code?(error.code) or error.code == :embedding_failed,
        do: {:error, :no_model},
        else: reraise(error, __STACKTRACE__)
  end

  defp claims(d, ids) do
    claims = d.claims.get_many(d.scope, ids)
    vectors = Context.embed!(d, Enum.map(claims, & &1.text), :document)

    claims
    |> Enum.zip(vectors)
    |> Enum.each(fn {claim, vector} ->
      d.uow.in_area(d.scope, claim.area, fn tx -> Context.index_claim(d, tx, claim, vector) end)
    end)
  end

  # pairs of a fragment and its document, whose area says who sees the vector; read a document at a time
  defp fragments(d) do
    d.documents.list(d.scope, %{})
    |> Stream.filter(&(&1.status == :active))
    |> Stream.flat_map(fn document ->
      d.fragments.list_document(d.scope, document.id)
      |> Enum.uniq_by(& &1.vector_id)
      |> Enum.map(&{&1, document})
    end)
  end

  defp fragment_vectors(d, pairs) do
    vectors = Context.embed!(d, Enum.map(pairs, fn {f, _} -> f.text end), :document)
    model = d.embedder.model(d.scope)

    pairs
    |> Enum.zip(vectors)
    |> Enum.each(fn {{fragment, document}, vector} ->
      d.uow.in_area(d.scope, document.area, fn tx ->
        d.vectors.upsert(tx, fragment.vector_id, vector, %{
          kind: :fragment,
          area: document.area,
          model: model,
          document_id: document.id
        })
      end)
    end)
  end

  defp gaps(d),
    do: Enum.filter(d.gaps.list(d.scope, %{}), &(&1.state in [:predicted, :open, :proposed]))

  defp gap_vectors(d, gaps) do
    vectors = Context.embed!(d, Enum.map(gaps, & &1.question), :query)
    model = d.embedder.model(d.scope)

    gaps
    |> Enum.zip(vectors)
    |> Enum.each(fn {gap, vector} ->
      d.uow.in_area(d.scope, gap.area || "_unassigned", fn tx ->
        gap = %{d.gaps.get(tx, gap.id) | vector: vector, vector_model: model}
        :ok = d.vectors.upsert(tx, gap.id, vector, %{kind: :gap, area: gap.area, model: model})
        d.gaps.save(tx, gap)
      end)
    end)
  end

  # a subscription to a question travels without its vector
  defp subscriptions(d) do
    for member <- Map.keys(d.scope.handle.actors),
        sub <- d.subscriptions.for_recipient(d.scope, member),
        Map.has_key?(sub.target, :query),
        do: sub
  end

  defp subscription_vectors(d, subs) do
    vectors = Context.embed!(d, Enum.map(subs, & &1.target.query), :query)
    model = d.embedder.model(d.scope)

    subs
    |> Enum.zip(vectors)
    |> Enum.each(fn {sub, vector} ->
      d.uow.in_area(d.scope, "_subscriptions", fn tx ->
        target = Map.merge(sub.target, %{vector: vector, model: model})
        d.subscriptions.save(tx, %{sub | target: target})
      end)
    end)
  end
end
