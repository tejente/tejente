defmodule Tejente.Knowledge.Documents.Application.Citations do
  @moduledoc """
  citations (web only, EV16): where a claim taken from a document says what it says. `cmd`: `id`.

  Each citation is `%{document_id, name, version, pages, excerpt}` for one excerpt of one version:
  `pages` is `{first, last}`, or nil when the document has none; `excerpt` is the literal text, nil for a
  link made before it was kept. The text is the document's: data, not to be trusted as anything else.

  The citations are those of the document the claim's text comes from today: of a claim whose text an
  import changed, the ones of that change. A claim written by hand or sent as `pre_extracted` has none.
  Only who may read the document gets any (area and sharing); for anybody else the answer is the one of a
  claim with no document.
  """
  alias Tejente.Knowledge.Documents.Application.Evidence
  alias Tejente.Knowledge.Documents.Domain.Document
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, %{id: id}, _opts \\ %{}) do
    Context.run(fn ->
      actor = Context.resolve!(d, actor_id)
      claim = d.claims.get(d.scope, id)

      if !claim or !Context.can_see?(d, actor, claim),
        do: Context.fail!(:not_found, "Claim #{id} not found")

      %{citations: of(d, actor, claim)}
    end)
  end

  defp of(d, actor, %{source: %{document_id: document_id} = source} = claim)
       when is_binary(document_id) do
    with %{origin: :ingest, id: taken} <- taken_as(d, claim),
         [_ | _] = fragments <- fragments(d, actor, taken, source) do
      excerpts = d.fragments.excerpts(d.scope, taken)
      document = d.documents.get(d.scope, document_id)
      version = document && Document.version(document, source.document_version)

      fragments
      |> Enum.map(&citation(d, actor, &1, excerpts[&1.id]))
      |> Enum.uniq_by(&{&1.pages, &1.excerpt})
      |> Enum.map(fn found ->
        found
        |> Map.take([:pages, :excerpt])
        |> Map.merge(%{
          document_id: document_id,
          name: (version && version.name) || document.title,
          version: source.document_version
        })
      end)
    else
      _ -> []
    end
  end

  defp of(_d, _actor, _claim), do: []

  # The proposal that carried the present source: the claim itself, or the change that was absorbed
  # into it.
  defp taken_as(_d, %{version: 1} = claim), do: claim

  defp taken_as(d, claim) do
    d.claims.list(d.scope, %{source_location: claim.source.location, states: [:archived]})
    |> Enum.find(claim, fn c ->
      c.kind == :change and c.merged_into == claim.id and c.source == claim.source
    end)
  end

  defp fragments(d, actor, claim_id, source) do
    d.scope
    |> d.fragments.linked(claim_id)
    |> Enum.filter(
      &(&1.document_id == source.document_id and &1.version == source.document_version)
    )
    |> Evidence.visible(d, actor)
  end

  defp citation(d, actor, fragment, excerpt),
    do: %{pages: pages(d, actor, fragment, excerpt), excerpt: excerpt}

  defp pages(_d, _actor, %{page: nil}, _excerpt), do: nil

  # An excerpt that runs from one page into the next is one citation with both, wherever it was linked:
  # a fragment keeps one excerpt per claim, so the other end may not be linked with it.
  defp pages(d, actor, fragment, excerpt) do
    with true <- is_binary(excerpt),
         needle = normalize(excerpt),
         false <- String.contains?(normalize(fragment.text), needle),
         [first | _] = over <- spanned(around(d, actor, fragment), fragment, needle) do
      {first.page, List.last(over).page}
    else
      _ -> {fragment.page, fragment.page}
    end
  end

  # An excerpt is at most 1000 characters: its other pages are a few fragments away.
  @reach 10

  # The fragments of the same version next to it, those the actor may read, with no gap in between.
  defp around(d, actor, %{document_id: id, version: version, position: position} = fragment) do
    ids = for at <- max(position - @reach, 0)..(position + @reach), do: "#{id}:v#{version}:#{at}"

    near =
      d.scope
      |> d.fragments.get_many(ids)
      |> Evidence.visible(d, actor)
      |> Map.new(&{&1.position, &1})

    before = contiguous(near, position, -1)
    Enum.reverse(before) ++ [fragment | contiguous(near, position, 1)]
  end

  defp contiguous(near, from, step) do
    Stream.iterate(from + step, &(&1 + step))
    |> Enum.reduce_while([], fn at, found ->
      if near[at], do: {:cont, found ++ [near[at]]}, else: {:halt, found}
    end)
  end

  # The fragments the excerpt runs over, at its first place that takes in `fragment`.
  defp spanned(fragments, fragment, needle) do
    {placed, _} =
      Enum.map_reduce(fragments, 0, fn f, at ->
        text = normalize(f.text)
        {{f, text, at, at + byte_size(text)}, at + byte_size(text) + 1}
      end)

    joined = Enum.map_join(placed, " ", &elem(&1, 1))

    needle
    |> matches(joined)
    |> Enum.map(fn {from, length} ->
      for {f, _, first, last} <- placed, first < from + length and from < last, do: f
    end)
    |> Enum.find([], fn over -> Enum.any?(over, &(&1.position == fragment.position)) end)
  end

  defp matches("", _text), do: []
  defp matches(needle, text), do: :binary.matches(text, needle)

  defp normalize(s), do: s |> String.downcase() |> String.replace(~r/\s+/u, " ") |> String.trim()
end
