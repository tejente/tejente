defmodule Tejente.NetworksContracts.EventsTest do
  use ExUnit.Case, async: true

  @events [
    Tejente.NetworksContracts.NetworkCreated,
    Tejente.NetworksContracts.NetworkSuspended,
    Tejente.NetworksContracts.NetworkResumed,
    Tejente.NetworksContracts.NetworkDeleted,
    Tejente.NetworksContracts.NetworkExpired,
    Tejente.NetworksContracts.MemberRemoved,
    Tejente.NetworksContracts.MemberChanged,
    Tejente.NetworksContracts.AreasChanged,
    Tejente.NetworksContracts.AreaRetirementRequested,
    Tejente.NetworksContracts.RoleCreated,
    Tejente.NetworksContracts.RoleUpdated,
    Tejente.NetworksContracts.RoleDeleted,
    Tejente.NetworksContracts.RoleArchived,
    Tejente.NetworksContracts.RoleMatrixChanged,
    Tejente.NetworksContracts.RoleGranted,
    Tejente.NetworksContracts.RoleRevoked,
    Tejente.NetworksContracts.RoleExpired,
    Tejente.NetworksContracts.NetworkRenamed,
    Tejente.NetworksContracts.NetworkSettingsChanged
  ]

  test "TN6 frozen payloads decode and round-trip" do
    for event <- @events do
      payload = File.read!("test/fixtures/events/#{event.name()}.json") |> Jason.decode!()
      assert {:ok, decoded} = event.from_map(payload)
      assert event.to_map(decoded) == payload
      assert {:error, {:invalid_payload, ^event, %{}}} = event.from_map(%{})
    end
  end
end
