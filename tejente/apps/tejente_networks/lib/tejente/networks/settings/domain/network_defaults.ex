defmodule Tejente.Networks.Settings.Domain.NetworkDefaults do
  @moduledoc """
  What the admin of a network fixes for all of it (NS1, NS2), pure: the description, four defaults, the two
  days of the health of pointers (ADR-063) and the similarity of their suggestions (ADR-064), both with no screen. Each is
  `nil` until someone sets it; an area's own value always wins over the network's, and the fixed value of the
  core is used when neither exists. Only the values the screen offers are valid.
  """
  @max_description 1000

  @ttl ~w(P6M P1Y P2Y never)
  @level ~w(open reviewed protected)
  @escalation ~w(P2D P3D P5D P7D)
  @warning ~w(P7D P14D P30D)

  @days [:pointer_freshness_days, :pointer_unanswered_days]
  @max_days 3650

  @fields [:description, :default_ttl, :default_level, :escalation_deadline, :expiry_warning] ++
            @days ++ [:pointer_suggestion_threshold]

  def fields, do: @fields
  def ttl_options, do: @ttl
  def level_options, do: @level
  def escalation_options, do: @escalation
  def warning_options, do: @warning

  @doc """
  The changes in `input` (only the keys it names), cleaned and checked. `nil` clears a value; a blank
  description clears it too. `{:error, field}` names the first invalid one.
  """
  @spec changes(map()) :: {:ok, map()} | {:error, atom()}
  def changes(input) do
    Enum.reduce_while(@fields, {:ok, %{}}, fn field, {:ok, acc} ->
      case input |> Map.fetch(field) |> check(field) do
        :skip -> {:cont, {:ok, acc}}
        {:ok, value} -> {:cont, {:ok, Map.put(acc, field, value)}}
        :error -> {:halt, {:error, field}}
      end
    end)
  end

  defp check(:error, _field), do: :skip
  defp check({:ok, nil}, _field), do: {:ok, nil}

  defp check({:ok, text}, :description) when is_binary(text) do
    case String.trim(text) do
      "" -> {:ok, nil}
      trimmed when byte_size(trimmed) > 0 -> description(trimmed)
    end
  end

  defp check({:ok, value}, :default_ttl), do: one_of(value, @ttl)
  defp check({:ok, value}, :default_level), do: one_of(value, @level)
  defp check({:ok, value}, :escalation_deadline), do: one_of(value, @escalation)
  defp check({:ok, value}, :expiry_warning), do: one_of(value, @warning)

  defp check({:ok, days}, field)
       when field in @days and is_integer(days) and days in 1..@max_days,
       do: {:ok, days}

  # a similarity, above 0 and up to 1
  defp check({:ok, value}, :pointer_suggestion_threshold)
       when is_number(value) and value > 0 and value <= 1,
       do: {:ok, value / 1}

  defp check({:ok, _}, _field), do: :error

  defp description(text),
    do: if(String.length(text) <= @max_description, do: {:ok, text}, else: :error)

  defp one_of(value, options), do: if(value in options, do: {:ok, value}, else: :error)

  @doc """
  The `defaults` object `NetworkConfig.parse/1` accepts (JSON keys): only what the network has set, and
  what the core needs to resolve (escalation and expiry notice).
  """
  @spec config(struct()) :: map()
  def config(settings) do
    %{}
    |> put("escalationDeadline", settings.escalation_deadline)
    |> put("expiryWarning", settings.expiry_warning)
    |> put("pointerFreshnessDays", settings.pointer_freshness_days)
    |> put("pointerUnansweredDays", settings.pointer_unanswered_days)
    |> put("pointerSuggestionThreshold", settings.pointer_suggestion_threshold)
  end

  defp put(map, _key, nil), do: map
  defp put(map, key, value), do: Map.put(map, key, value)
end
