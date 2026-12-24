defmodule Tejente.AccountsContracts.EventsTest do
  use ExUnit.Case, async: true

  @events [
    Tejente.AccountsContracts.UserRegistered,
    Tejente.AccountsContracts.UserDeleted,
    Tejente.AccountsContracts.UserRoleGranted,
    Tejente.AccountsContracts.UserRoleRevoked,
    Tejente.AccountsContracts.ApiKeyCreated,
    Tejente.AccountsContracts.ApiKeyRevoked,
    Tejente.AccountsContracts.AgentRevokedByAdmin,
    Tejente.AccountsContracts.NetworkAdminActed,
    Tejente.AccountsContracts.ApiKeyUpdated,
    Tejente.AccountsContracts.UserCreatedByAdmin,
    Tejente.AccountsContracts.PasswordReset,
    Tejente.AccountsContracts.PasswordChanged,
    Tejente.AccountsContracts.PasswordRecovered,
    Tejente.AccountsContracts.CodeLogin
  ]

  test "frozen payloads decode and round-trip" do
    for event <- @events do
      payload = File.read!("test/fixtures/events/#{event.name()}.json") |> Jason.decode!()
      assert {:ok, decoded} = event.from_map(payload)
      assert event.to_map(decoded) == payload
      assert {:error, {:invalid_payload, ^event, %{}}} = event.from_map(%{})
    end
  end
end
