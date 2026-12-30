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

  test "FM75 the refusal carries the documents and the submissions, and one stored before still decodes" do
    event = Tejente.KnowledgeContracts.AreaRetirementRejected
    path = "test/fixtures/events/#{event.name()}.submissions.json"
    payload = path |> File.read!() |> Jason.decode!()

    assert {:ok, %{counts: %{"documents" => 2, "submissions" => 3}} = decoded} =
             event.from_map(payload)

    assert event.to_map(decoded) == payload

    assert {:error, {:invalid_payload, ^event, _}} =
             event.from_map(put_in(payload["counts"]["submissions"], "3"))
  end
end
