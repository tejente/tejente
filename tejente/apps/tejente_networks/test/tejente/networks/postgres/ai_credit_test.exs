defmodule Tejente.Networks.Postgres.AiCreditTest do
  # AIK7, AIK8: the row of the credit of a network and the monthly cap, as in production.
  use Tejente.Networks.Test.DataCase, async: false

  alias Tejente.Networks.Networks.Domain.Registration

  alias Tejente.Networks.Networks.Infrastructure.Persistence.EctoRegistrationRepository,
    as: Registrations

  alias Tejente.Networks.Settings.Domain.AiCredit

  alias Tejente.Networks.Settings.Infrastructure.Persistence.EctoAiCreditRepository, as: Credits

  @moduletag :postgres

  defp credit(network, usd),
    do: %AiCredit{
      network_id: network,
      credit_usd: Decimal.new(usd),
      granted_at: ~U[2026-12-27 10:00:00.000001Z]
    }

  test "AIK7 one row per network, read, listed and deleted by network" do
    assert Credits.get("estudio") == nil
    assert :ok = Credits.save(credit("taller", "2.00"))
    assert :ok = Credits.save(credit("estudio", "1.00"))
    assert :ok = Credits.save(credit("estudio", "1.50"))

    assert %AiCredit{credit_usd: usd, granted_at: ~U[2026-12-27 10:00:00.000001Z]} =
             Credits.get("estudio")

    assert Decimal.equal?(usd, "1.50")
    assert Enum.map(Credits.list(), & &1.network_id) == ["estudio", "taller"]
    assert :ok = Credits.delete("estudio")
    assert Credits.get("estudio") == nil
    assert %AiCredit{} = Credits.get("taller")
  end

  test "AIK7 the table takes no credit of zero or less" do
    for usd <- ["0", "-1"] do
      assert_raise Ecto.InvalidChangesetError, fn -> Credits.save(credit("estudio", usd)) end
    end
  end

  test "AIK8 the monthly cap is 100.00 until it is saved, and keeps two decimals" do
    assert Decimal.equal?(Registrations.get().ai_monthly_cap_usd, "100.00")
    assert :ok = Registrations.save(%Registration{ai_monthly_cap_usd: Decimal.new("12.35")})
    assert Decimal.equal?(Registrations.get().ai_monthly_cap_usd, "12.35")

    Repo.query!("UPDATE networks.registration SET ai_monthly_cap_usd = DEFAULT")
    assert Decimal.equal?(Registrations.get().ai_monthly_cap_usd, "100.00")
  end
end
