defmodule Tejente.Networks.Networks.Domain.Registration do
  @moduledoc """
  Whether whoever wants to may register on the instance and create a network of their own (OR1), and the limits of
  the networks born that way: how many there may be, how many invitations each one sends in a day (OR4, OR6),
  the MB of files each one keeps (OR10) and the days the ones created from now on last, 0 for no end (OR12).
  One for the whole instance; closed until it is opened.

  It also says who pays the AI of the networks born from now on (OR16): `:visitor_key`, their own OpenRouter key,
  or `:instance_credit`, the instance with a credit of `ai_credit_usd` each (more than 0, at most 1,000); and the
  most the AI credits may spend in a month (AIK8): more than 0, at most 100,000. Both amounts are in USD with two
  decimals. None of the three is one of `limits/0`.
  """

  # how far each limit may go
  @ranges [
    max_networks: 1..10_000,
    invitations_per_day: 0..1_000,
    storage_mb: 1..1_000_000,
    days: 0..3_650
  ]

  @max_amounts %{ai_credit_usd: Decimal.new(1_000), ai_monthly_cap_usd: Decimal.new(100_000)}
  @amounts Map.keys(@max_amounts)
  @payments [:visitor_key, :instance_credit]

  defstruct open: false,
            max_networks: 50,
            invitations_per_day: 20,
            storage_mb: 200,
            days: 0,
            ai_payment: :visitor_key,
            ai_credit_usd: Decimal.new("1.00"),
            ai_monthly_cap_usd: Decimal.new("100.00")

  @type t :: %__MODULE__{
          open: boolean(),
          max_networks: pos_integer(),
          invitations_per_day: non_neg_integer(),
          storage_mb: pos_integer(),
          days: non_neg_integer(),
          ai_payment: :visitor_key | :instance_credit,
          ai_credit_usd: Decimal.t(),
          ai_monthly_cap_usd: Decimal.t()
        }

  @doc "The limits, in the order they are shown."
  @spec limits() :: [atom()]
  def limits, do: Keyword.keys(@ranges)

  @doc "OR18: whether the credits reached the monthly cap. With `spent` unknown (nil) there is nothing left."
  @spec cap_reached?(t(), Decimal.t() | nil) :: boolean()
  def cap_reached?(_registration, nil), do: true

  def cap_reached?(%__MODULE__{ai_monthly_cap_usd: cap}, spent),
    do: Decimal.compare(spent, cap) != :lt

  @doc "What is left of the monthly cap, never below zero; nil with `spent` unknown."
  @spec ai_left(t(), Decimal.t() | nil) :: Decimal.t() | nil
  def ai_left(_registration, nil), do: nil

  def ai_left(%__MODULE__{ai_monthly_cap_usd: cap}, spent),
    do: Decimal.max(Decimal.sub(cap, spent), 0)

  @doc "Everything the instance keeps of it: what `change/2` takes and what is stored."
  @spec fields() :: [atom()]
  def fields, do: [:open, :ai_payment] ++ @amounts ++ limits()

  @doc "The registration with `changes`; what they do not name stays."
  @spec change(t(), map()) :: {:ok, t()} | {:error, {:invalid, module(), atom()}}
  def change(%__MODULE__{} = registration, changes) do
    changes = Map.take(changes, fields())

    case Enum.find(changes, &(not valid?(&1))) do
      nil -> {:ok, struct!(registration, amounts(changes))}
      {field, _} -> {:error, {:invalid, __MODULE__, field}}
    end
  end

  defp valid?({:open, value}), do: is_boolean(value)
  defp valid?({:ai_payment, value}), do: value in @payments
  defp valid?({field, value}) when field in @amounts, do: amount?(value, @max_amounts[field])
  defp valid?({field, value}), do: is_integer(value) and value in @ranges[field]

  # an amount of money: a whole number or a decimal, never a float, and no special values
  defp amount?(value, max) when is_integer(value), do: amount?(Decimal.new(value), max)

  defp amount?(%Decimal{coef: coef} = value, max) when is_integer(coef),
    do:
      Decimal.compare(value, 0) == :gt and Decimal.compare(value, max) != :gt and
        Decimal.equal?(value, Decimal.round(value, 2))

  defp amount?(_value, _max), do: false

  # the amounts that are kept, always as decimals of two places
  defp amounts(changes) do
    Map.new(changes, fn
      {field, value} when field in @amounts and is_integer(value) ->
        {field, value |> Decimal.new() |> Decimal.round(2)}

      {field, value} when field in @amounts ->
        {field, Decimal.round(value, 2)}

      other ->
        other
    end)
  end
end
