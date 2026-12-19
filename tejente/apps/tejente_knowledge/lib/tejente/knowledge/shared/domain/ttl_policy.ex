defmodule Tejente.Knowledge.Shared.Domain.TtlPolicy do
  @moduledoc """
  Default validity of a claim from its area's TTL (ADR-012). With per-tag TTLs the shortest one among the
  claim's tags wins, then `"default"`; `nil` when nothing applies. A tag TTL longer than `"default"` still
  wins (see `docs/MIGRATION-NOTES.md`).

  Durations are validated when the network settings are loaded (ID3); an
  invalid one raises `Tejente.Knowledge.Shared.Domain.DomainError` here.
  """
  alias Tejente.Knowledge.Shared.Domain.IsoDuration

  @type ttl :: nil | String.t() | %{optional(String.t()) => String.t()}

  @spec default_valid_until(%{optional(:ttl) => ttl()}, DateTime.t(), [String.t()]) ::
          DateTime.t() | nil
  def default_valid_until(policy, now, tags \\ []) do
    case Map.get(policy, :ttl) do
      nil ->
        nil

      iso when is_binary(iso) ->
        after_now(now, iso)

      ttl when is_map(ttl) ->
        by_tag(ttl, now, for(tag <- tags, Map.has_key?(ttl, tag), do: after_now(now, ttl[tag])))
    end
  end

  defp by_tag(%{"default" => default}, now, []), do: after_now(now, default)
  defp by_tag(_ttl, _now, []), do: nil
  defp by_tag(_ttl, _now, dates), do: Enum.min(dates, DateTime)

  defp after_now(now, iso), do: IsoDuration.add(now, IsoDuration.new!(iso))
end
