defmodule TejenteWeb.Costs do
  @moduledoc """
  Presentation of the AI cost panels (ADR-048): money, tokens, percentages, day series and bar
  widths. One place for both screens, so the superadmin and the network admin read the same numbers.
  No domain rule lives here; the reports come already aggregated.
  """
  use Gettext, backend: TejenteWeb.Gettext

  alias TejenteWeb.Format

  @doc "A number with `decimals` decimals, with the separators of the language (`1,842.50`, `1.842,50`)."
  def number(value, decimals \\ 0), do: value |> to_float() |> Format.fixed(decimals)

  @doc "Money in USD as the active language writes it: `$18.42` in `en`, `18,42 $` in `es`."
  def money(value, decimals \\ 2),
    do: gettext("$%{amount}", amount: number(value, decimals))

  @doc "What the instance paid of a spend: all of it but what went with the key of the network (AIK5)."
  def by_instance(%{cost: cost, own_key_cost: own}), do: Decimal.sub(cost, own)

  @doc "Whether part of a spend was paid with the key of a network."
  def own_key?(%{own_key_cost: own}), do: Decimal.compare(own, 0) == :gt

  @doc "`1,234 calls`, `1 call`: the count written as the language does."
  def calls(count),
    do: ngettext("%{calls} call", "%{calls} calls", count, calls: number(count))

  @doc "An amount for the CSV: dot as the decimal separator, no symbol."
  def amount(value, decimals \\ 4) do
    value
    |> to_float()
    |> :erlang.float_to_binary(decimals: decimals)
  end

  @doc "Tokens in a compact form: `3,1 M`, `61 k`, `840`."
  def tokens(value) when is_integer(value) do
    cond do
      value >= 1_000_000 -> number(value / 1_000_000, 1) <> " M"
      value >= 1_000 -> number(value / 1_000, 0) <> " k"
      true -> number(value, 0)
    end
  end

  def tokens(_value), do: "0"

  @doc "A share (0–1 or more) as a percentage: `46%` in `en`, `46 %` in `es`."
  def percent(value), do: gettext("%{value}%", value: number(to_float(value) * 100, 0))

  @doc "The width of a bar, 0–100, against the biggest value of the list."
  def width(value, max) do
    max = to_float(max)
    value = to_float(value)

    if max <= 0, do: 0, else: round(value / max * 100) |> max(0) |> min(100)
  end

  @doc "The biggest cost of the rows."
  def max_cost(rows), do: rows |> Enum.map(& &1.cost) |> Enum.reduce(Decimal.new(0), &bigger/2)

  @doc "Adds `width` (0–100) to every row, against the biggest cost."
  def with_width(rows) do
    max = max_cost(rows)
    Enum.map(rows, &Map.put(&1, :width, width(&1.cost, max)))
  end

  @doc """
  One point per day of the report range, including the days without spend, so the chart has no
  gaps. `weekend?` marks Saturday and Sunday.
  """
  def day_series(days, range) do
    by_date = Map.new(days, &{&1.date, &1})
    from = local_date(range.from, range.timezone)
    to = local_date(range.to, range.timezone)

    Date.range(from, to)
    |> Enum.map(fn date ->
      day = Map.get(by_date, date, %{date: date, cost: Decimal.new(0), calls: 0})
      Map.put(day, :weekend?, Date.day_of_week(date) in [6, 7])
    end)
  end

  @doc "`December 1–13, 2026` or `1–13 de diciembre de 2026`, or both months when the range crosses one."
  def range_label(range) do
    from = local_date(range.from, range.timezone)
    to = local_date(range.to, range.timezone)
    Format.date_range(from, to)
  end

  @doc "The hour of a timestamp in the report time zone: `12:41`."
  def at_time(nil, _timezone), do: "—"
  def at_time(at, timezone), do: at |> in_zone(timezone) |> Format.time()

  @doc "`today 12:41`, `yesterday 12:41` or `Dec 2` for a last call."
  def last_seen(nil, _timezone), do: "—"

  def last_seen(at, timezone) do
    date = local_date(at, timezone)
    today = local_date(DateTime.utc_now(), timezone)

    cond do
      date == today -> gettext("today %{time}", time: at_time(at, timezone))
      date == Date.add(today, -1) -> gettext("yesterday %{time}", time: at_time(at, timezone))
      true -> Format.day_month(date)
    end
  end

  @doc "`claude-haiku-5.5` for `anthropic/claude-haiku-5.5`."
  def short_model(nil), do: "—"
  def short_model(model), do: model |> String.split("/") |> List.last()

  @doc "What a metered operation is, in the words of the screens."
  def operation_label("extract-claims" <> _), do: gettext("Ingest · extract claims")
  def operation_label("claim-questions" <> _), do: gettext("Ingest · questions per claim")
  def operation_label("verify-claims" <> _), do: gettext("Ingest · verify claims")
  def operation_label("inverse-questions" <> _), do: gettext("Explore · inverse questions")
  def operation_label("embedding:query"), do: gettext("Search · embedding (question)")
  def operation_label("embedding:document"), do: gettext("Ingest · embedding (document)")
  def operation_label("embedding:probe"), do: gettext("Instance · embeddings probe")
  def operation_label("key_check"), do: gettext("Settings · test of the network's key")
  def operation_label("embed_pointer"), do: gettext("Pointers · embedding")
  def operation_label(operation), do: operation

  @doc "The member a row belongs to."
  def actor_label(nil), do: gettext("Instance")
  def actor_label("system"), do: gettext("Background jobs")
  def actor_label(actor), do: actor

  @doc "The key of a call: its name, the web session or the background jobs."
  def key_label(%{api_key_name: name}) when is_binary(name), do: name
  def key_label(%{origin: :system}), do: gettext("Background jobs")
  def key_label(_row), do: gettext("Web session")

  @doc "`ok`, `warning` or `over` for the budget state, in the active language."
  def budget_word(:ok), do: gettext("ok")
  def budget_word(:warn), do: gettext("warning")
  def budget_word(:over), do: gettext("over")

  @doc "A budget value for a form: `15`, `0.8` → `80`."
  def decimal_input(%Decimal{} = value) do
    value
    |> Decimal.round(2)
    |> Decimal.to_string(:normal)
  end

  def decimal_input(value) when is_float(value) do
    value
    |> :erlang.float_to_binary(decimals: 2)
    |> trim_zeros()
  end

  def decimal_input(value), do: to_string(value)

  @doc "A fraction like 0.8 as a whole percentage for a form."
  def percent_input(%Decimal{} = value) do
    value
    |> Decimal.mult(100)
    |> Decimal.round(0)
    |> Decimal.to_string(:normal)
  end

  def percent_input(value) when is_float(value),
    do: value |> Kernel.*(100) |> round() |> to_string()

  def percent_input(value), do: to_string(value)

  @doc "The local date of a timestamp in a time zone."
  def local_date(%DateTime{} = at, timezone),
    do: at |> in_zone(timezone) |> DateTime.to_date()

  defp in_zone(at, timezone) do
    case DateTime.shift_zone(at, timezone) do
      {:ok, local} -> local
      _ -> at
    end
  end

  defp trim_zeros(text) do
    text
    |> String.trim_trailing("0")
    |> String.trim_trailing(".")
  end

  defp to_float(%Decimal{} = value), do: Decimal.to_float(value)
  defp to_float(value) when is_integer(value), do: value * 1.0
  defp to_float(value) when is_float(value), do: value
  defp to_float(_value), do: 0.0

  defp bigger(value, acc), do: if(Decimal.compare(value, acc) == :gt, do: value, else: acc)
end
