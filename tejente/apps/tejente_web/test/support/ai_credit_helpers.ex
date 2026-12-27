defmodule TejenteWeb.Test.AiCreditHelpers do
  @moduledoc "An AI credit of a network and what was spent of it, as the screens read them (AIK7–AIK9)."
  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Shared.Infrastructure.EctoAiUsageLog
  alias Tejente.Networks.Networks.Application.ChangeRegistration
  alias Tejente.Networks.Settings.Domain.AiCredit
  alias Tejente.Networks.Settings.Infrastructure.Persistence.EctoAiCreditRepository, as: Credits
  alias Tejente.Shared.Actor

  @doc "Grants `usd` to `network`, which is born demanding a key of its own (AIK7)."
  def grant(network, usd \\ "1.00") do
    :ok =
      Credits.save(%AiCredit{
        network_id: network,
        credit_usd: Decimal.new(usd),
        granted_at: DateTime.utc_now()
      })

    demand(network)
  end

  def demand(network) do
    %{num_rows: 1} =
      Tejente.Networks.Shared.Infrastructure.Repo.query!(
        "UPDATE networks.networks SET own_ai_key_required = true WHERE id = $1",
        [network]
      )
  end

  @doc "A call of `network` paid with its credit, now: its cost counts for the network and for the month."
  def spend(network, usd) do
    :ok =
      EctoAiUsageLog.record(Scope.new(network), %{
        at: DateTime.utc_now() |> DateTime.truncate(:millisecond),
        kind: "embedding",
        operation: "test",
        model: "a/embed",
        cost: Decimal.new(usd),
        cost_source: "provider",
        status: "ok",
        ai_credit: true
      })
  end

  @doc "Sets the monthly cap of the instance (AIK8)."
  def cap(usd) do
    {:ok, _} =
      ChangeRegistration.run(%{
        actor: Actor.user("root", ["networks.registration.manage"]),
        ai_monthly_cap_usd: Decimal.new(usd)
      })

    :ok
  end
end
