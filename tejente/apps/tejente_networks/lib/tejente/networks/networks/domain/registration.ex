defmodule Tejente.Networks.Networks.Domain.Registration do
  @moduledoc """
  Whether whoever wants to may register on the instance and create a network of their own (OR1), and the limits of
  the networks born that way: how many there may be, how many invitations each one sends in a day (OR4, OR6),
  the MB of files each one keeps (OR10) and the days the ones created from now on last, 0 for no end (OR12).
  One for the whole instance; closed until it is opened.

  It also keeps the most the AI credits may spend in a month, in USD (AIK8): more than 0, at most 100,000 and two
  decimals. It is not one of `limits/0`: no screen shows it yet.
  """

  # how far each limit may go
  @ranges [
    max_networks: 1..10_000,
    invitations_per_day: 0..1_000,
    storage_mb: 1..1_000_000,
    days: 0..3_650
  ]

  @max_monthly_cap Decimal.new(100_000)

  defstruct open: false,
            max_networks: 50,
            invitations_per_day: 20,
            storage_mb: 200,
            days: 0,
            ai_monthly_cap_usd: Decimal.new("100.00")

  @type t :: %__MODULE__{
          open: boolean(),
          max_networks: pos_integer(),
          invitations_per_day: non_neg_integer(),
          storage_mb: pos_integer(),
          days: non_neg_integer(),
          ai_monthly_cap_usd: Decimal.t()
        }

  @doc "The limits, in the order they are shown."
  @spec limits() :: [atom()]
  def limits, do: Keyword.keys(@ranges)

  @doc "The registration with `changes`; what they do not name stays."
  @spec change(t(), map()) :: {:ok, t()} | {:error, {:invalid, module(), atom()}}
  def change(%__MODULE__{} = registration, changes) do
    changes = Map.take(changes, [:open, :ai_monthly_cap_usd | limits()])

    case Enum.find(changes, &(not valid?(&1))) do
      nil -> {:ok, struct!(registration, amounts(changes))}
      {field, _} -> {:error, {:invalid, __MODULE__, field}}
    end
  end

  defp valid?({:open, value}), do: is_boolean(value)
  defp valid?({:ai_monthly_cap_usd, value}), do: amount?(value, @max_monthly_cap)
  defp valid?({field, value}), do: is_integer(value) and value in @ranges[field]

  # an amount of money: a whole number or a decimal, never a float, and no special values
  defp amount?(value, max) when is_integer(value), do: amount?(Decimal.new(value), max)

  defp amount?(%Decimal{coef: coef} = value, max) when is_integer(coef),
    do:
      Decimal.compare(value, 0) == :gt and Decimal.compare(value, max) != :gt and
        Decimal.equal?(value, Decimal.round(value, 2))

  defp amount?(_value, _max), do: false

  defp amounts(%{ai_monthly_cap_usd: value} = changes) when is_integer(value),
    do: amounts(%{changes | ai_monthly_cap_usd: Decimal.new(value)})

  defp amounts(%{ai_monthly_cap_usd: value} = changes),
    do: %{changes | ai_monthly_cap_usd: Decimal.round(value, 2)}

  defp amounts(changes), do: changes
end
