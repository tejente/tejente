defmodule Tejente.Knowledge.Shared.Domain.AiCredit do
  @moduledoc """
  AIK9: how the spend of an AI credit is counted and where the credit stands. The one rule, for the stop
  (`OpenRouter`) and for the screens (OR19–OR21), so that they never disagree.
  """

  @type state :: :in_use | :own_key | :spent | :capped | :unknown

  @type facts :: %{
          own_key?: boolean(),
          credit_usd: Decimal.t(),
          spent: Decimal.t() | :unknown,
          monthly_cap_usd: Decimal.t(),
          month_spent: Decimal.t() | :unknown
        }

  @doc "The instant spending counts from: the grant, to the millisecond, as the rows are written."
  @spec since(DateTime.t()) :: DateTime.t()
  def since(granted_at), do: DateTime.truncate(granted_at, :millisecond)

  @doc "The UTC month of `now`, a time in UTC: its first day."
  @spec month(DateTime.t()) :: Date.t()
  def month(now), do: now |> DateTime.to_date() |> Date.beginning_of_month()

  @doc "Whether a limit is reached: equality is."
  @spec reached?(Decimal.t(), Decimal.t()) :: boolean()
  def reached?(spent, limit), do: Decimal.compare(spent, limit) != :lt

  @doc """
  The first of these that holds: a key of its own, so the credit is not looked at (AIK7); what the network spent
  cannot be read; the credit is spent; what the month spent cannot be read; the cap is reached; in use.
  """
  @spec state(facts()) :: state()
  def state(%{own_key?: true}), do: :own_key
  def state(%{spent: :unknown}), do: :unknown

  def state(facts) do
    cond do
      reached?(facts.spent, facts.credit_usd) -> :spent
      facts.month_spent == :unknown -> :unknown
      reached?(facts.month_spent, facts.monthly_cap_usd) -> :capped
      true -> :in_use
    end
  end
end
