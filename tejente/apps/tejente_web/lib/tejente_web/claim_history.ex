defmodule TejenteWeb.ClaimHistory do
  @moduledoc """
  The history of a claim in the words of the page (VF1): what happened, who did it (and through which
  agent) and, mixed in by date, the questions the reader asked that it answered. Pure functions over
  what `History` (with `detail: true`) and `ClaimUsage` answer. Texts go through Gettext (I18N3); dates
  are written by `Format`.
  """
  use Gettext, backend: TejenteWeb.Gettext

  alias TejenteWeb.Format

  @doc "Newest first: `%{at, who, text}`."
  def lines(entries, mine, names) do
    events =
      for e <- entries, do: %{at: e.at, who: who(e, names), text: text(e.type, e[:data] || %{})}

    asked =
      for q <- mine,
          do: %{
            at: q.at,
            who: gettext("You"),
            text: gettext("You used it to answer “%{question}”", question: q.question)
          }

    Enum.sort_by(events ++ asked, & &1.at, {:desc, DateTime})
  end

  defp who(%{actor: "system"}, _names), do: gettext("The network")

  defp who(%{agent: agent} = e, names),
    do:
      gettext("Agent “%{agent}”, by %{name}",
        agent: agent,
        name: Map.get(names, e.actor, e.actor)
      )

  defp who(e, names), do: Map.get(names, e.actor, e.actor)

  defp text("ProposalCreated", %{type: :change}), do: gettext("Proposes a change")
  defp text("ProposalCreated", %{type: :move}), do: gettext("Proposes moving it to another area")
  defp text("ProposalCreated", _data), do: gettext("Proposal")
  defp text("ClaimPublished", _data), do: gettext("Published")

  defp text("VersionApproved", %{version: v}),
    do: gettext("New version approved (v%{version})", version: v)

  defp text("VersionApproved", _data), do: gettext("New version approved")
  defp text("ClaimRejected", data), do: with_reason(gettext("Rejected"), data)

  defp text("ClaimRenewed", %{valid_until: %DateTime{} = d}),
    do: gettext("Renewed until %{date}", date: Format.date(d))

  defp text("ClaimRenewed", _data), do: gettext("Renewed, no expiry")
  defp text("ClaimArchived", data), do: with_reason(gettext("Archived"), data)
  defp text("ClaimArchiveUndone", data), do: with_reason(gettext("Archive undone"), data)
  defp text("ClaimRejectionUndone", data), do: with_reason(gettext("Rejection undone"), data)
  defp text("ClaimsMerged", _data), do: gettext("Merged with another claim")
  defp text("ClaimExpiryWarned", _data), do: gettext("Warning: it is about to expire")
  defp text("ClaimExpired", _data), do: gettext("Expired")
  defp text("ClaimMarkedSuspect", _data), do: gettext("Marked as suspect")
  defp text("SuspicionCleared", _data), do: gettext("The suspicion is cleared")
  defp text("LinkCreated", _data), do: gettext("Linked to another claim")
  defp text("LinkRepointed", _data), do: gettext("Links moved")
  defp text("SourceCaptured", _data), do: gettext("Copy of the original saved")
  defp text("DisputeOpened", _data), do: gettext("Disputed")

  defp text("DisputeEvidenceAdded", data),
    do: with_reason(gettext("New reason in the dispute"), data)

  defp text("DisputeEscalated", _data), do: gettext("The dispute is escalated")

  defp text("DisputeResolved", %{outcome: :dismissed}),
    do: gettext("Dispute dismissed: the claim stands")

  defp text("DisputeResolved", %{outcome: :upheld} = data),
    do: with_reason(gettext("Dispute upheld"), data)

  defp text("DisputeResolved", _data), do: gettext("Dispute resolved")
  defp text(_type, _data), do: gettext("Change recorded")

  defp with_reason(words, %{reason: reason}) when is_binary(reason) and reason != "",
    do: "#{words}: #{reason}"

  defp with_reason(words, _data), do: words
end
