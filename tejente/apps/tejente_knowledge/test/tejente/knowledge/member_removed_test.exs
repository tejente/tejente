defmodule Tejente.Knowledge.MemberRemovedTest do
  # MB3: a member who leaves a network loses their subscriptions in the core, and only theirs.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture, except: [setup: 0, setup: 1]

  alias Tejente.Knowledge.Subscriptions.Application.{RemoveMemberSubscriptions, Subscribe}
  alias Tejente.Knowledge.Subscriptions.Infrastructure.MemberRemovedSubscriber
  alias Tejente.Knowledge.Test.Fixture
  alias Tejente.NetworksContracts.MemberRemoved

  test "MB3 removes every subscription of the member and no one else's" do
    w = Fixture.setup()
    claim = active_claim(w, area: "projects", text: "The Benimaclet site opens at 7:30.")

    {:ok, %{subscription_id: mine}} =
      Subscribe.run(w.d, "pedro", %{request_id: req(), target: %{claim: claim}})

    {:ok, %{subscription_id: other}} =
      Subscribe.run(w.d, "marta", %{request_id: req(), target: %{claim: claim}})

    assert {:ok, %{removed: 1}} = RemoveMemberSubscriptions.run(w.d, "pedro")
    assert w.d.subscriptions.get(w.d.scope, mine) == nil
    assert %{id: ^other} = w.d.subscriptions.get(w.d.scope, other)
    assert {:ok, %{removed: 0}} = RemoveMemberSubscriptions.run(w.d, "pedro")
  end

  test "MB3 the subscriber handles the event and is idempotent" do
    w = Fixture.setup()
    claim = active_claim(w, area: "projects", text: "The Benimaclet site opens at 7:30.")

    {:ok, %{subscription_id: mine}} =
      Subscribe.run(w.d, "pedro", %{request_id: req(), target: %{claim: claim}})

    event = %MemberRemoved{network_id: Fixture.network(), actor_id: "pedro"}
    assert :ok = MemberRemovedSubscriber.handle(event, w.d)
    assert :ok = MemberRemovedSubscriber.handle(event, w.d)
    assert w.d.subscriptions.get(w.d.scope, mine) == nil
    assert MemberRemovedSubscriber.subscribed_to() == [MemberRemoved]
  end
end
