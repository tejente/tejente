defmodule Tejente.Shared.UuidTest do
  use ExUnit.Case, async: true

  defmodule SomeId do
    use Tejente.Shared.Uuid
  end

  test "accepts UUIDs and normalises case" do
    assert {:ok, %SomeId{value: "6f1c2c84-9d4f-4b1a-9a43-6d2a2b3c4d5e"}} =
             SomeId.new("6F1C2C84-9D4F-4B1A-9A43-6D2A2B3C4D5E")
  end

  test "rejects malformed values" do
    assert {:error, {:invalid, SomeId, :format}} = SomeId.new("not-a-uuid")
    assert {:error, {:invalid, SomeId, :type}} = SomeId.new(nil)
  end
end
