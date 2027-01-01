defmodule TejenteWeb.Format do
  @moduledoc """
  I18N4: dates and numbers as the active language writes them. A small table per language, no `ex_cldr`:
  adding a language is adding a row to `@formats`; one that has none is written as `en`.

  The language is the one of the process (`TejenteWeb.Locale`); every function also takes it
  as an explicit last argument.
  """

  @backend TejenteWeb.Gettext

  @formats %{
    "en" => %{
      months: ~w(Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec),
      month_names:
        ~w(January February March April May June July August September October November December),
      date: :month_first,
      clock: :twelve,
      decimal: ".",
      group: ","
    },
    "es" => %{
      months: ~w(ene feb mar abr may jun jul ago sep oct nov dic),
      month_names:
        ~w(enero febrero marzo abril mayo junio julio agosto septiembre octubre noviembre diciembre),
      date: :day_first,
      clock: :twenty_four,
      decimal: ",",
      group: "."
    }
  }

  @doc ~s|`Dec 17, 2026` in `en`, `17 dic 2026` in `es`.|
  @spec date(Date.t() | DateTime.t() | NaiveDateTime.t() | nil, String.t()) :: String.t()
  def date(value, locale \\ current())
  def date(nil, _locale), do: ""
  def date(%{year: _, month: _, day: _} = value, locale), do: do_date(value, table(locale))

  @doc ~s|`Dec 17, 2026, 6:36 PM` in `en`, `17 dic 2026, 18:36` in `es`.|
  @spec datetime(DateTime.t() | NaiveDateTime.t() | nil, String.t()) :: String.t()
  def datetime(value, locale \\ current())
  def datetime(nil, _locale), do: ""

  def datetime(%{year: _, hour: hour, minute: minute} = value, locale) do
    table = table(locale)
    do_date(value, table) <> ", " <> clock(hour, minute, table.clock)
  end

  @doc ~s|`Dec 17` in `en`, `17 dic` in `es`: a day without its year.|
  @spec day_month(Date.t() | DateTime.t() | NaiveDateTime.t(), String.t()) :: String.t()
  def day_month(value, locale \\ current())

  def day_month(%{month: month, day: day}, locale) do
    table = table(locale)
    name = Enum.at(table.months, month - 1)

    case table.date do
      :month_first -> "#{name} #{day}"
      :day_first -> "#{day} #{name}"
    end
  end

  @doc ~s|`12:41 PM` in `en`, `12:41` in `es`.|
  @spec time(DateTime.t() | NaiveDateTime.t(), String.t()) :: String.t()
  def time(%{hour: hour, minute: minute}, locale \\ current()),
    do: clock(hour, minute, table(locale).clock)

  @doc """
  A range of days: `December 1–13, 2026` in `en`, `1–13 de diciembre de 2026` in `es`; when it crosses a
  month, `Nov 30 – Dec 2` and `30 nov – 2 dic`.
  """
  @spec date_range(Date.t(), Date.t(), String.t()) :: String.t()
  def date_range(from, to, locale \\ current()) do
    table = table(locale)

    if from.year == to.year and from.month == to.month do
      month = Enum.at(table.month_names, from.month - 1)

      case table.date do
        :month_first -> "#{month} #{from.day}–#{to.day}, #{from.year}"
        :day_first -> "#{from.day}–#{to.day} de #{month} de #{from.year}"
      end
    else
      day_month(from, locale) <> " – " <> day_month(to, locale)
    end
  end

  @doc ~s|A size in bytes: `512 KB`, `1.5 MB`, `5 GB` (`1,5 MB` in `es`).|
  @spec bytes(non_neg_integer() | nil, String.t()) :: String.t()
  def bytes(value, locale \\ current())
  def bytes(nil, _locale), do: ""
  def bytes(value, locale) when value < 1024, do: number(value, locale) <> " B"
  def bytes(value, locale), do: scaled(value / 1024, ~w(KB MB GB TB), locale)

  defp scaled(value, [unit | rest], locale) when value < 1024 or rest == [] do
    rounded = Float.round(value, 1)
    whole = trunc(rounded)
    shown = if rounded == whole, do: whole, else: rounded
    number(shown, locale) <> " " <> unit
  end

  defp scaled(value, [_ | rest], locale), do: scaled(value / 1024, rest, locale)

  @doc ~s|`1,234,567.5` in `en`, `1.234.567,5` in `es`. A float keeps at most two decimals.|
  @spec number(number() | nil, String.t()) :: String.t()
  def number(value, locale \\ current())
  def number(nil, _locale), do: ""

  def number(value, locale) when is_integer(value), do: do_number(value, nil, table(locale))

  def number(value, locale) when is_float(value) do
    [int, frac] =
      value |> Float.round(2) |> :erlang.float_to_binary(decimals: 2) |> String.split(".")

    do_number(String.to_integer(int), String.trim_trailing(frac, "0"), table(locale), value < 0)
  end

  @doc ~s|Exactly `decimals` decimals: `1,842.50` in `en`, `1.842,50` in `es`. For money, where `.50` is not `.5`.|
  @spec fixed(number(), non_neg_integer(), String.t()) :: String.t()
  def fixed(value, decimals, locale \\ current()) do
    table = table(locale)
    [int, frac] = value |> :erlang.float_to_binary(decimals: decimals) |> split_decimals()
    negative? = String.starts_with?(int, "-")
    digits = int |> String.trim_leading("-") |> group(table.group)
    sign = if negative?, do: "-", else: ""
    sign <> digits <> if(frac == "", do: "", else: table.decimal <> frac)
  end

  @doc ~s|An amount for a text field, two decimals and no thousands: `1842.50` in `en`, `1842,50` in `es`.|
  @spec field(Decimal.t(), String.t()) :: String.t()
  def field(%Decimal{} = value, locale \\ current()) do
    value
    |> Decimal.round(2)
    |> Decimal.to_string(:normal)
    |> String.replace(".", table(locale).decimal)
  end

  defp split_decimals(text) do
    case String.split(text, ".") do
      [int, frac] -> [int, frac]
      [int] -> [int, ""]
    end
  end

  defp do_number(int, frac, table, negative? \\ false) do
    sign = if int < 0 or negative?, do: "-", else: ""
    digits = int |> abs() |> Integer.to_string() |> group(table.group)
    sign <> digits <> if(frac in [nil, ""], do: "", else: table.decimal <> frac)
  end

  defp group(digits, separator) do
    digits
    |> String.reverse()
    |> String.replace(~r/(\d{3})(?=\d)/, "\\1" <> String.reverse(separator))
    |> String.reverse()
  end

  defp do_date(%{year: year, month: month, day: day}, table) do
    name = Enum.at(table.months, month - 1)

    case table.date do
      :month_first -> "#{name} #{day}, #{year}"
      :day_first -> "#{day} #{name} #{year}"
    end
  end

  defp clock(hour, minute, :twenty_four), do: "#{hour}:#{pad(minute)}"

  defp clock(hour, minute, :twelve) do
    suffix = if hour < 12, do: "AM", else: "PM"
    "#{rem(hour + 11, 12) + 1}:#{pad(minute)} #{suffix}"
  end

  defp pad(value), do: value |> Integer.to_string() |> String.pad_leading(2, "0")

  defp table(locale), do: Map.get(@formats, locale) || Map.fetch!(@formats, "en")

  defp current, do: Gettext.get_locale(@backend)
end
