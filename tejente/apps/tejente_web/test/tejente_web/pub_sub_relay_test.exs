defmodule TejenteWeb.PubSubRelayTest do
  use ExUnit.Case, async: true

  alias Tejente.NetworksContracts.NetworkSuspended
  alias TejenteWeb.PubSubRelay

  test "TN11 an event of a network reaches the subscribers of that network only" do
    PubSubRelay.subscribe("acme")
    event = %NetworkSuspended{network_id: "acme"}

    assert :ok = PubSubRelay.handle(event)
    assert_receive {:domain_event, ^event}

    assert :ok = PubSubRelay.handle(%NetworkSuspended{network_id: "globex"})
    refute_receive {:domain_event, %{network_id: "globex"}}
  end

  test "MB4 a member change reaches the screens of its network" do
    assert Tejente.NetworksContracts.MemberChanged in PubSubRelay.subscribed_to()

    PubSubRelay.subscribe("acme")

    event = %Tejente.NetworksContracts.MemberChanged{
      network_id: "acme",
      actor_id: "luis",
      kind: "person",
      roles: ["role:writer"],
      admin: false
    }

    assert :ok = PubSubRelay.handle(event)
    assert_receive {:domain_event, ^event}
  end

  test "TN11 topics are prefixed by network" do
    assert PubSubRelay.topic("acme") == "domain_events:acme"
    assert PubSubRelay.topic() == "domain_events"
  end

  test "an event with no network goes to the general topic" do
    PubSubRelay.subscribe()
    assert :ok = PubSubRelay.handle(%{id: 1})
    assert_receive {:domain_event, %{id: 1}}
  end
end
