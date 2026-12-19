defmodule TejenteWeb.ClaimReason do
  @moduledoc """
  Why a claim is not plainly active, in the language of the person (VF1), from what `get_claim` answers. The core writes
  its own notice in English, for agents. Pure; `nil` for an active claim.
  """
  use Gettext, backend: TejenteWeb.Gettext

  alias TejenteWeb.Format

  def of(claim) do
    case state(claim) ++ Enum.map(Map.get(claim, :causes, []), &cause/1) do
      [] -> nil
      parts -> parts |> Enum.uniq() |> Enum.join("; ")
    end
  end

  defp state(%{state: :disputed, dispute_reason: reason}) when is_binary(reason),
    do: [gettext("In dispute: %{reason}", reason: reason)]

  defp state(%{state: :expired, valid_until: %DateTime{} = at}),
    do: [gettext("It expired on %{date} and has not been renewed", date: Format.date(at))]

  defp state(%{state: :expired}), do: [gettext("It has expired and has not been renewed")]
  defp state(%{state: :historical}), do: [gettext("Historical: it is no longer current")]
  defp state(_claim), do: []

  defp cause(%{text: nil, origin: origin}),
    do: gettext("It depends on a claim that %{what}", what: happened(origin))

  defp cause(%{text: text, origin: origin}),
    do: gettext("It depends on “%{text}”, which %{what}", text: text, what: happened(origin))

  defp happened(:change), do: gettext("has changed")
  defp happened(:archive), do: gettext("has been archived")
  defp happened(:expiry), do: gettext("has expired")
  defp happened(:dispute), do: gettext("is in dispute")
  defp happened(:source_changed), do: gettext("comes from a source that has changed")
end
