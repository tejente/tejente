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
      |> Enum.reduce([], &gather(&2, &1, excerpts[&1.id]))
      |> Enum.reverse()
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

  # An excerpt that runs from one page into the next is one citation: it is in neither alone. An excerpt
  # that is whole in each of two places is cited at each.
  defp gather([last | rest], %{page: page} = fragment, excerpt)
       when is_integer(page) and is_binary(excerpt) do
    {first, to} = last.pages || {nil, nil}

    if last.excerpt == excerpt and last.position == fragment.position - 1 and is_integer(to) and
         (page - to) in [0, 1] and last.partial and partial?(fragment, excerpt) do
      [%{last | pages: {first, page}, position: fragment.position} | rest]
    else
      [citation(fragment, excerpt), last | rest]
    end
  end

  defp gather(found, fragment, excerpt), do: [citation(fragment, excerpt) | found]

  defp citation(fragment, excerpt) do
    %{
      pages: fragment.page && {fragment.page, fragment.page},
      excerpt: excerpt,
      position: fragment.position,
      partial: is_binary(excerpt) and partial?(fragment, excerpt)
    }
  end

  defp partial?(fragment, excerpt),
    do: not String.contains?(normalize(fragment.text), normalize(excerpt))

  defp normalize(s), do: s |> String.downcase() |> String.replace(~r/\s+/u, " ") |> String.trim()
end
