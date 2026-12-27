defmodule Tejente.Knowledge.AiCreditRuleTest do
  # OR19: the one rule of where an AI credit stands, the same the stop counts with (AIK9).
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Shared.Domain.AiCredit

  defp state(spent, month_spent, own_key? \\ false) do
    AiCredit.state(%{
      own_key?: own_key?,
      credit_usd: Decimal.new("1.00"),
      spent: amount(spent),
      monthly_cap_usd: Decimal.new("100"),
      month_spent: amount(month_spent)
    })
  end

  defp amount(:unknown), do: :unknown
  defp amount(value), do: Decimal.new(value)

  test "OR19 is in use while both limits are over what was spent" do
    assert state("0", "0") == :in_use
    assert state("0.9999999999", "99.99") == :in_use
  end

  test "OR19 equality is spent, for the credit and for the month" do
    assert state("1", "0") == :spent
    assert state("1.5", "0") == :spent
    assert state("0", "100") == :capped
  end

  test "OR19 the own key comes first, then the credit, then the month" do
    assert state("2", "200", true) == :own_key
    assert state(:unknown, :unknown, true) == :own_key
    assert state("2", "200") == :spent
    assert state("0", "200") == :capped
  end

  test "OR19 what cannot be read is unknown, in the order the stop reads it" do
    assert state(:unknown, "0") == :unknown
    assert state(:unknown, "200") == :unknown
    assert state("1", :unknown) == :spent
    assert state("0", :unknown) == :unknown
  end

  test "OR19 counts from the grant to the millisecond and by the UTC month" do
    assert AiCredit.since(~U[2026-12-27 10:00:00.123456Z]) == ~U[2026-12-27 10:00:00.123Z]
    assert AiCredit.month(~U[2026-12-31 23:59:59.999Z]) == ~D[2026-12-01]
  end
end
