defmodule Tejente.Knowledge.MeTest do
  # WB1: who the caller is in the network and where they can decide (header and owner buttons of the web).
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Shared.Application.Me

  defp world, do: Tejente.Knowledge.Test.Fixture.setup()

  test "WB1 says who the actor is and the areas it decides in" do
    w = world()

    assert {:ok,
            %{
              id: "luis",
              kind: :person,
              roles: ["role:technical-architect"],
              decides: ["regulations"]
            }} = Me.run(w.d, "luis")

    assert {:ok, %{decides: ["building-solutions"]}} = Me.run(w.d, "ana")
  end

  test "WB1 a member with no ownership decides nowhere, and an agent not even with a delegation to renew" do
    w = world()
    assert {:ok, %{decides: []}} = Me.run(w.d, "pedro")
    # `agent:prices` may only renew in building-solutions: approving stays with the owner
    assert {:ok, %{kind: :agent, decides: []}} = Me.run(w.d, "agent:prices")
  end

  test "WB1 an unknown actor is refused" do
    assert {:error, %{code: :unknown_actor}} = Me.run(world().d, "nobody")
  end
end
