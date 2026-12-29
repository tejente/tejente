defmodule TejenteWeb.Diagrams.PendingSystemsTest do
  # XN3 (SPRINT-149, ADR-142): the picture of what waits says where case data would go.
  use ExUnit.Case, async: true

  alias TejenteWeb.Diagrams.PendingSheet

  test "XN3 the picture of pending names the systems a waiting workflow tells" do
    item = %{
      id: "wfv_1",
      area: "projects",
      since: nil,
      expires_at: nil,
      closes_with: nil,
      view: %{
        label: :workflow_change,
        text: "Delivery",
        systems: [%{name: "Acme ERP", change: :added, events: ["case.started"]}]
      }
    }

    view = %{
      who: "marta",
      key: nil,
      totals: %{total: 1},
      groups: [%{type: :workflow, urgency: :blocks, items: [item]}]
    }

    svg =
      view
      |> PendingSheet.svg(%{names: %{}, date: ~D[2026-12-29], max_lines: 4})
      |> inspect(limit: :infinity, printable_limit: :infinity)

    assert svg =~ "Acme ERP"
  end
end
