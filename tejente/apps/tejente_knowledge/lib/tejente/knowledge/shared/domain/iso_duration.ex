defmodule Tejente.Knowledge.Shared.Domain.IsoDuration do
  @moduledoc """
  ISO 8601 date durations `PnYnMnWnD`.

  `add/2` reproduces the JavaScript `Date` arithmetic exactly:
  years, then months, then days, in UTC; a day that does not exist in the target
  month overflows into the next one (31 January + P1M = 3 March, not 28 February).
  See `docs/MIGRATION-NOTES.md`.
  """
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @enforce_keys [:value, :years, :months, :weeks, :days]
  defstruct [:value, :years, :months, :weeks, :days]

  @type t :: %__MODULE__{
          value: String.t(),
          years: non_neg_integer(),
          months: non_neg_integer(),
          weeks: non_neg_integer(),
          days: non_neg_integer()
        }

  @pattern ~r/^P(?:([0-9]+)Y)?(?:([0-9]+)M)?(?:([0-9]+)W)?(?:([0-9]+)D)?$/

  @spec new(term()) :: {:ok, t()} | {:error, DomainError.t()}
  def new(iso) when is_binary(iso) and iso != "P" do
    case Regex.run(@pattern, iso) do
      nil ->
        invalid(iso)

      [_ | parts] ->
        [y, m, w, d] =
          parts |> Enum.concat(List.duplicate("", 4)) |> Enum.take(4) |> Enum.map(&int/1)

        {:ok, %__MODULE__{value: iso, years: y, months: m, weeks: w, days: d}}
    end
  end

  def new(iso), do: invalid(iso)

  @spec new!(String.t()) :: t()
  def new!(iso) do
    case new(iso) do
      {:ok, duration} -> duration
      {:error, error} -> raise error
    end
  end

  @spec add(DateTime.t(), t()) :: DateTime.t()
  def add(%DateTime{} = from, %__MODULE__{} = d) do
    date = DateTime.to_date(from)
    after_years = overflow(date.year + d.years, date.month, date.day)
    month_index = after_years.year * 12 + after_years.month - 1 + d.months
    after_months = overflow(div(month_index, 12), rem(month_index, 12) + 1, after_years.day)
    final = Date.add(after_months, d.weeks * 7 + d.days)
    DateTime.new!(final, DateTime.to_time(from), "Etc/UTC")
  end

  @doc "The most days `add/2` moves a date by, whatever the date."
  @spec longest_days(t()) :: non_neg_integer()
  def longest_days(%__MODULE__{} = d),
    do: d.years * 366 + d.months * 31 + d.weeks * 7 + d.days

  # JavaScript Date semantics: day `day` of `month`, overflowing into the next months.
  defp overflow(year, month, day), do: Date.add(Date.new!(year, month, 1), day - 1)

  defp int(""), do: 0
  defp int(digits), do: String.to_integer(digits)

  defp invalid(iso),
    do: {:error, DomainError.new(:invalid_duration, "Unsupported duration: #{inspect(iso)}")}
end
