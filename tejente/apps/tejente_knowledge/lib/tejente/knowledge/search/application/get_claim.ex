defmodule Tejente.Knowledge.Search.Application.GetClaim do
  @moduledoc """
  get_claim (web only, WB8): one claim as a search result shows it, for the claim's own page.
  Invisible claims do not exist (`:not_found`). Read-only, no events.

  `cmd`: `id`. Returns `{:ok, claim}` with `id`, `text`, `type`, `kind`, `state`, `owner`, `area`,
  `valid_until`, `source`, `pointer`, `tags`, `about`, `version`, `links` (of a proposal: the links an ingest suggested for it), `questions` (the phrasings an
  import generated for it), `pending` (the open proposals about it that the actor can see),
  `escalation_days` (how long a dispute of it waits before it escalates), `causes` (why it is suspect:
  `%{origin, text}` of the claim that changed, `text` nil when unseen), `dispute_reason`, `alias_index` (what search matches it by: version, whether it is
  current and the indexed phrasings, or `nil` when the sweep has not run) and `notice`. With `include_evidence`, also `evidence`: the fragments of the documents it was taken
  from that the actor may read, labelled as unapproved text with their document, version, hash,
  page (when the document has pages) and
  position (request 13, EV7).
  """
  alias Tejente.Knowledge.Documents.Application.Evidence
  alias Tejente.Knowledge.Pointers.Application.Answers
  alias Tejente.Knowledge.Search.Application.Search
  alias Tejente.Knowledge.Shared.Application.{Context, Deps, ReviewQueue}
  alias Tejente.Knowledge.Shared.Domain.{DomainError, IsoDuration, WritePolicy}

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> get(d, actor_id, cmd) end)

  # What search can match this claim by: the version its aliases were written for and the
  # phrasings themselves (ADR-039). `nil` means the sweep has not processed it yet.
  defp alias_index(d, claim) do
    case d.lexical.alias_version(d.scope, claim.id) do
      nil ->
        nil

      version ->
        %{
          version: version,
          current: version == claim.version,
          questions: d.lexical.alias_questions(d.scope, claim.id)
        }
    end
  end

  # The import's phrasings, or the ones the alias sweep generated and cached (ADR-039).
  defp questions(d, claim) do
    case claim.import && claim.import[:questions] do
      questions when is_list(questions) and questions != [] -> questions
      _ -> d.questions.get(d.scope, claim.id, claim.version) || []
    end
  end

  # A change or a move waiting for the owner, so the page can say so (VF1).
  defp pending(d, actor, claim) do
    filter = %{area: claim.area, states: [:proposed], about: claim.id}

    for c <- d.claims.list(d.scope, filter),
        Context.can_see?(d, actor, c),
        do: %{id: c.id, kind: c.kind, text: c.text, author: c.author}
  end

  defp causes(d, actor, claim) do
    for cause <- claim.suspicion_causes do
      root = ReviewQueue.visible(d, actor, cause.root)
      %{origin: cause.origin, text: root && root.text}
    end
  end

  defp dispute_reason(d, %{state: :disputed} = claim) do
    case d.disputes.find_open_involving(d.scope, claim.id) do
      [open | _] -> List.first(open.reasons)
      [] -> nil
    end
  end

  defp dispute_reason(_d, _claim), do: nil

  defp escalation_days(d, area_id) do
    case d.areas.get(d.scope, area_id) do
      nil ->
        nil

      area ->
        now = Context.now(d)
        deadline = IsoDuration.new!(WritePolicy.escalation_deadline(area.policy))
        div(DateTime.diff(IsoDuration.add(now, deadline), now), 86_400)
    end
  end

  defp get(d, actor_id, %{id: id} = cmd) do
    actor = Context.resolve!(d, actor_id)
    claim = d.claims.get(d.scope, id)

    if !claim or !Context.can_see?(d, actor, claim),
      do: Context.fail!(:not_found, "Claim #{id} not found")

    claim_view(d, actor, claim)
    |> put_pointers(d, actor, claim)
    |> put_evidence(d, actor, claim, cmd[:include_evidence])
  end

  # Only a linked claim carries the key (PT20).
  defp put_pointers(view, d, actor, claim) do
    case Answers.for_claims(d, actor, [claim.id])[claim.id] do
      nil -> view
      pointers -> Map.put(view, :pointers, pointers)
    end
  end

  defp put_evidence(view, d, actor, claim, true),
    do: Map.put(view, :evidence, Evidence.for_claim(d, actor, claim.id))

  defp put_evidence(view, _d, _actor, _claim, _), do: view

  defp claim_view(d, actor, claim) do
    %{
      id: claim.id,
      text: claim.text,
      type: claim.type,
      kind: claim.kind,
      state: claim.state,
      owner: claim.owner,
      area: claim.area,
      valid_until: claim.valid_until,
      source: %{location: claim.source.location, excerpt: claim.source[:excerpt]},
      pointer: claim.pointer,
      tags: claim.tags || [],
      about: claim.about,
      pending: pending(d, actor, claim),
      escalation_days: escalation_days(d, claim.area),
      causes: causes(d, actor, claim),
      dispute_reason: dispute_reason(d, claim),
      questions: questions(d, claim),
      links: ReviewQueue.links_of(d, actor, claim),
      version: claim.version,
      alias_index: alias_index(d, claim),
      instruction: Search.instruction_for(claim),
      notice: Search.notice_for(d, actor, claim)
    }
  end
end
