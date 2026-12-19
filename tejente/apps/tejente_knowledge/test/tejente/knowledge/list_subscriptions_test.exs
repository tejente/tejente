defmodule Tejente.Knowledge.ListSubscriptionsTest do
  # LS1 (ADR-042): a member recovers its subscriptions without having kept their ids.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Subscriptions.Application.{ListSubscriptions, Subscribe}
  alias Tejente.Knowledge.Test.InMemory.Clock

  defp subscribe(w, actor, cmd) do
    {:ok, r} = Subscribe.run(w.d, actor, Map.put(cmd, :request_id, req()))
    r
  end

  defp list(w, actor) do
    {:ok, %{subscriptions: subscriptions}} = ListSubscriptions.run(w.d, actor)
    subscriptions
  end

  test "LS1 lists only the caller's subscriptions, with target, events and end" do
    w = setup()
    wool = active_claim(w, area: "building-solutions", text: "Zone B uses mineral wool.")
    a = subscribe(w, "marta", %{target: %{claim: wool}, events: [:change]})
    b = subscribe(w, "marta", %{target: %{area: "projects"}})
    c = subscribe(w, "marta", %{target: %{query: "mineral wool", areas: ["projects"]}})
    _other = subscribe(w, "pedro", %{target: %{claim: wool}})

    assert [first, second, third] = list(w, "marta")

    assert first == %{
             id: a.subscription_id,
             target: %{claim: wool},
             events: [:change],
             until: a.until
           }

    assert second.id == b.subscription_id
    assert second.target == %{area: "projects"}
    # The question and its areas, never the vector kept to match it.
    assert third.id == c.subscription_id
    assert third.target == %{query: "mineral wool", areas: ["projects"]}

    assert list(w, "luis") == []
  end

  test "LS1 a cancelled or finished subscription is not listed" do
    now = ~U[2026-12-13 00:00:00Z]
    w = Tejente.Knowledge.Test.Fixture.setup(now: now)
    a = subscribe(w, "marta", %{target: %{area: "projects"}, until: ~U[2026-12-20 00:00:00Z]})
    b = subscribe(w, "marta", %{target: %{area: "regulations"}})
    c = subscribe(w, "marta", %{target: %{area: "building-solutions"}})
    subscribe(w, "marta", %{cancel: c.subscription_id})

    assert Enum.map(list(w, "marta"), & &1.id) == [a.subscription_id, b.subscription_id]
    # Past its end it is gone from the list, even before the purge removes it.
    Clock.set(w.env, a.until)
    assert Enum.map(list(w, "marta"), & &1.id) == [b.subscription_id]
  end
end
