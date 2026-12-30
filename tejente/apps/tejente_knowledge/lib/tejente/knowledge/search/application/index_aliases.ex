defmodule Tejente.Knowledge.Search.Application.IndexAliases do
  @moduledoc """
  index_claim_aliases (ADR-039): give an active claim the phrasings people use, so `search`
  finds it by any of them without a language model in the query path.

  The phrasings come from the claim's import (`import.questions`, generated at ingest), from
  the question cache, or from the model, in that order. Each one is kept only if it passes
  the round trip the claim's own text already passes: an active claim is among the three
  nearest to the phrasing. The source excerpt is indexed as a lexical alias only: it is the
  document's vocabulary, not a question.

  Idempotent per claim version: `alias_version/2` on the lexical index says what is already indexed. Every
  embedding is computed before the transaction that writes the rows and replaces the
  previous version's aliases.
  """
  alias Tejente.Knowledge.Shared.Application.{AskLlm, Context, Deps}
  alias Tejente.Knowledge.Shared.Application.Prompts.ClaimQuestions
  alias Tejente.Knowledge.Shared.Domain.{AiStopped, DomainError}

  @round_trip 3
  @excerpt_chars 600
  @min_excerpt 20

  @spec run(Deps.t(), String.t(), map()) :: {:ok, map()} | {:error, term()}
  def run(%Deps{} = d, claim_id, _opts \\ %{}), do: Context.run(fn -> index(d, claim_id) end)

  @doc "Whether the claim is to be indexed: it is there, active, and its aliases are not of its version."
  @spec missing?(Deps.t(), String.t()) :: boolean()
  def missing?(%Deps{} = d, id) do
    claim = d.claims.get(d.scope, id)
    claim == nil or skip(d, claim) == nil
  end

  defp index(d, id) do
    claim = d.claims.get(d.scope, id) || Context.fail!(:not_found, "Claim #{id} not found")

    case skip(d, claim) do
      nil -> write_unless_stopped(d, claim)
      why -> %{claim: id, indexed: 0, dropped: 0, skipped: why}
    end
  end

  defp skip(d, claim) do
    cond do
      claim.kind != :claim or claim.state != :active -> :not_active
      d.lexical.alias_version(d.scope, claim.id) == claim.version -> :current
      true -> nil
    end
  end

  # AIK11: with the AI of the network stopped nothing is written and a later tick tries again. The model and the
  # embedder are asked before the transaction of the rows.
  defp write_unless_stopped(d, claim) do
    write(d, claim)
  rescue
    error in DomainError ->
      if AiStopped.code?(error.code),
        do: later(claim),
        else: reraise(error, __STACKTRACE__)
  end

  defp later(claim), do: %{claim: claim.id, indexed: 0, dropped: 0, skipped: :no_model}

  defp write(d, claim) do
    case questions(d, claim) do
      :unavailable ->
        # No model and nothing from the import: retried on a later tick, nothing written.
        later(claim)

      {:ok, questions} ->
        vectors = if questions == [], do: [], else: Context.embed!(d, questions, :query)

        kept =
          questions
          |> Enum.zip(vectors)
          |> Enum.filter(fn {_question, vector} -> round_trip?(d, claim, vector) end)

        excerpt = excerpt(d, claim)
        dropped = length(questions) - length(kept)

        if kept == [] and excerpt == nil do
          # Nothing to index for this version: leave the marker so the sweep stops asking.
          mark_none(d, claim)
          %{claim: claim.id, indexed: 0, dropped: dropped}
        else
          write_rows(d, claim, kept, excerpt, dropped)
        end
    end
  end

  # A row without words: never matches a query, records that this version was processed.
  defp mark_none(d, claim) do
    d.uow.in_area(d.scope, claim.area, fn tx ->
      :ok = d.vectors.remove_aliases(tx, claim.id)
      :ok = d.lexical.remove_aliases(tx, claim.id)
      d.lexical.upsert(tx, "#{claim.id}#none", "", meta(d, claim))
    end)
  end

  defp write_rows(d, claim, kept, excerpt, dropped) do
    d.uow.in_area(d.scope, claim.area, fn tx ->
      :ok = d.vectors.remove_aliases(tx, claim.id)
      :ok = d.lexical.remove_aliases(tx, claim.id)
      put_aliases(d, tx, claim, kept)
      if excerpt, do: put_excerpt(d, tx, claim, excerpt)

      %{claim: claim.id, indexed: length(kept), dropped: dropped}
    end)
  end

  defp put_aliases(d, tx, claim, kept) do
    kept
    |> Enum.with_index(1)
    |> Enum.each(fn {{question, vector}, n} ->
      put_alias(d, tx, claim, "#{claim.id}#q#{n}", question, vector)
    end)
  end

  defp questions(d, claim) do
    case d.questions.get(d.scope, claim.id, claim.version) do
      [first | _] = cached when is_binary(first) ->
        {:ok, Enum.take(cached, d.config.claim_questions)}

      _ ->
        generate(d, claim)
    end
  end

  defp generate(d, claim) do
    with {:ok, asked} <- asked(d, claim) do
      questions = asked |> Enum.filter(&is_binary/1) |> Enum.take(d.config.claim_questions)
      if questions != [], do: d.questions.save(d.scope, claim.id, claim.version, questions)
      {:ok, questions}
    end
  end

  defp asked(_d, %{import: %{questions: questions}}) when is_list(questions) and questions != [],
    do: {:ok, questions}

  defp asked(d, claim) do
    case AskLlm.ask(d, ClaimQuestions, %{claims: [%{id: claim.id, text: claim.text}]}) do
      nil -> :unavailable
      answered -> {:ok, Map.get(answered, claim.id, [])}
    end
  end

  # The claim must be among the three nearest to its own phrasing, as an answerable question is.
  defp round_trip?(d, claim, vector),
    do:
      d.vectors.nearest(d.scope, vector, @round_trip, %{kinds: [:claim]})
      |> Enum.any?(&(&1.id == claim.id))

  defp excerpt(d, %{source: source}) do
    with true <- d.config[:alias_excerpt],
         text when is_binary(text) <- source[:excerpt],
         text = String.trim(text),
         true <- String.length(text) >= @min_excerpt do
      String.slice(text, 0, @excerpt_chars)
    else
      _ -> nil
    end
  end

  defp excerpt(_d, _claim), do: nil

  defp put_alias(d, tx, claim, id, text, vector) do
    meta = meta(d, claim)

    :ok = d.vectors.upsert(tx, id, vector, Map.put(meta, :model, d.embedder.model(d.scope)))
    :ok = d.lexical.upsert(tx, id, text, meta)
  end

  defp put_excerpt(d, tx, claim, text),
    do: d.lexical.upsert(tx, "#{claim.id}#src", text, meta(d, claim))

  defp meta(d, claim),
    do: %{
      area: claim.area,
      kind: claim.kind,
      type: claim.type,
      claim_id: claim.id,
      origin: :alias,
      version: claim.version,
      model: d.embedder.model(d.scope)
    }
end
