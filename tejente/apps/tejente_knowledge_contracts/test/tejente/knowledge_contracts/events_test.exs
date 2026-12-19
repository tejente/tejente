defmodule Tejente.KnowledgeContracts.EventsTest do
  use ExUnit.Case, async: true

  @events [
    Tejente.KnowledgeContracts.AreaRetirementConfirmed,
    Tejente.KnowledgeContracts.AreaRetirementRejected
  ]

  test "AR4 frozen payloads decode and round-trip" do
    for event <- @events do
      payload = File.read!("test/fixtures/events/#{event.name()}.json") |> Jason.decode!()
      assert {:ok, decoded} = event.from_map(payload)
      assert event.to_map(decoded) == payload
      assert {:error, {:invalid_payload, ^event, %{}}} = event.from_map(%{})
    end
  end
end
