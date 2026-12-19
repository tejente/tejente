defmodule Tejente.Knowledge.Shared.Domain.AiBudget do
  @moduledoc """
  A network's monthly AI budget (ADR-048): an alert, never a hard limit. The instance admin sets
  it; the network admin only reads it. Amounts are USD, the month is the calendar month in the
  reporting time zone.

  The amounts are floats here: the domain has no database types, and the comparison only decides a
  warning. The report keeps the exact `Decimal` amounts the database returned.
  """
  @enforce_keys [:network_id, :monthly_limit, :alert_at, :updated_at, :updated_by]
  defstruct [:network_id, :monthly_limit, :alert_at, :updated_at, :updated_by]

  @type t :: %__MODULE__{
          network_id: String.t(),
          monthly_limit: float(),
          alert_at: float(),
          updated_at: DateTime.t(),
          updated_by: String.t()
        }

  @doc "Validates a monthly limit (> 0) and an alert threshold (0 < x <= 1)."
  @spec new(map()) :: {:ok, t()} | {:error, :invalid_limit | :invalid_alert_at}
  def new(attrs) do
    with {:ok, limit} <- number(attrs[:monthly_limit]),
         :ok <- positive(limit) do
      with {:ok, alert} <- number(attrs[:alert_at]),
           :ok <- threshold(alert) do
        {:ok,
         %__MODULE__{
           network_id: attrs[:network_id],
           monthly_limit: limit,
           alert_at: alert,
           updated_at: attrs[:updated_at],
           updated_by: attrs[:updated_by]
         }}
      else
        _ -> {:error, :invalid_alert_at}
      end
    else
      _ -> {:error, :invalid_limit}
    end
  end

  @doc "Spent over the limit (0 when there is no limit)."
  @spec share(t(), number()) :: float()
  def share(%__MODULE__{monthly_limit: limit}, spent) when limit > 0, do: spent / limit
  def share(_budget, _spent), do: 0.0

  @doc "`:ok`, `:warn` at or above the threshold, `:over` at or above the limit."
  @spec status(t(), number()) :: :ok | :warn | :over
  def status(%__MODULE__{} = budget, spent) do
    cond do
      spent >= budget.monthly_limit -> :over
      share(budget, spent) >= budget.alert_at -> :warn
      true -> :ok
    end
  end

  defp positive(value) when value > 0, do: :ok
  defp positive(_value), do: :error

  defp threshold(value) when value > 0 and value <= 1, do: :ok
  defp threshold(_value), do: :error

  defp number(value) when is_integer(value), do: {:ok, value * 1.0}
  defp number(value) when is_float(value), do: {:ok, value}

  defp number(value) when is_binary(value) do
    case Float.parse(value |> String.trim() |> String.replace(",", ".")) do
      {number, ""} -> {:ok, number}
      _ -> :error
    end
  end

  defp number(_value), do: :error
end
