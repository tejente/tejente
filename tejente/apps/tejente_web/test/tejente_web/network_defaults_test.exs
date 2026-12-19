defmodule TejenteWeb.NetworkDefaultsTest do
  @moduledoc "NS3: the escalation and the expiry notice resolve as area > network > fixed, as the core reads them."
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Knowledge.Disputes.Application.Dispute
  alias Tejente.Knowledge.Shared.Application.Deps
  alias Tejente.Knowledge.Shared.Domain.WritePolicy
  alias Tejente.Networks.Settings.Application.UpdateNetworkSettings
  alias Tejente.Shared.Actor
  alias TejenteWeb.Composition
  alias TejenteWeb.Test.McpHelpers

  @opened ~U[2026-12-01 09:00:00Z]

  setup do
    McpHelpers.create_network("estudio", [
      %{"id" => "projects", "owner" => "role:partner", "policy" => %{"level" => "open"}},
      %{
        "id" => "legal",
        "owner" => "role:lawyer",
        "policy" => %{"level" => "reviewed", "escalationDeadline" => "P7D"}
      }
    ])

    {_conn, admin} = log_in(build_conn())
    McpHelpers.add_member("estudio", admin, "ana", [], true)
    %{admin: Actor.user(admin.id, [])}
  end

  defp deps do
    {:ok, config, _status} = Composition.load_config("estudio")
    Composition.deps("estudio", config)
  end

  defp days_to_escalate(d, area) do
    policy = d.areas.get(d.scope, area).policy
    DateTime.diff(Dispute.escalates_at(policy, @opened), @opened, :day)
  end

  test "NS3 with no setting the escalation and the expiry notice are the fixed ones" do
    d = deps()
    assert days_to_escalate(d, "projects") == 14
    assert days_to_escalate(d, "legal") == 7
    assert d.config.expiry_warning == "P14D"
    assert d.config.expiry_warning == Deps.default_config().expiry_warning
    assert WritePolicy.escalation_deadline(%WritePolicy{}) == "P14D"
  end

  test "NS3 a network escalation of 3 days applies to an area without its own, not to one with 7",
       %{
         admin: admin
       } do
    {:ok, _} =
      UpdateNetworkSettings.run(%{
        actor: admin,
        network: "estudio",
        escalation_deadline: "P3D",
        expiry_warning: "P30D"
      })

    d = deps()
    assert days_to_escalate(d, "projects") == 3
    assert days_to_escalate(d, "legal") == 7
    assert d.config.expiry_warning == "P30D"
  end

  test "NS3 clearing the network values goes back to the fixed ones", %{admin: admin} do
    input = %{actor: admin, network: "estudio"}
    {:ok, _} = UpdateNetworkSettings.run(Map.put(input, :escalation_deadline, "P2D"))
    assert days_to_escalate(deps(), "projects") == 2

    {:ok, _} =
      UpdateNetworkSettings.run(
        Map.merge(input, %{escalation_deadline: nil, expiry_warning: nil})
      )

    assert days_to_escalate(deps(), "projects") == 14
    assert deps().config.expiry_warning == "P14D"
  end
end
