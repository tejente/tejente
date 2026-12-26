defmodule Tejente.Knowledge.Test.Contracts.SubscriptionStoreContract do
  @moduledoc false

  # The cases of `OtherStoresContract` and `WebReadsContract` check what each callback finds; these check its
  # order, replace on save, rollback and isolation.
  defmacro __using__(_opts) do
    quote location: :keep do
      import Tejente.Knowledge.Test.Contracts.Helpers

      describe "SubscriptionStore order, replace, rollback and networks" do
        test "CT6 lists in the order of the first save, keeping a replaced one in place" do
          a = adapters()
          s = a.d.subscriptions
          claim = %{claim: "claim_1"}
          area = %{area: "regulations"}

          save_subs(a, [
            sub("s3", claim),
            sub("s1", claim),
            sub("s2", claim),
            sub("a3", area),
            sub("a1", %{area: "regulations", tag: "prices"}),
            sub("q3", query(0)),
            sub("q1", query(0, ["projects"]))
          ])

          save_subs(a, [
            sub("s3", claim, until: day(25)),
            sub("a3", area, until: day(25)),
            sub("q3", query(0), until: day(25))
          ])

          assert ids(s.for_claim(a.d.scope, "claim_1")) == ~w(s3 s1 s2)
          assert ids(s.for_area(a.d.scope, "regulations")) == ~w(a3 a1)
          assert ids(s.near_queries(a.d.scope, axis(0), 0.8)) == ~w(q3 q1)
          assert ids(s.for_recipient(a.d.scope, "pedro")) == ~w(s3 s1 s2 a3 a1 q3 q1)
          assert s.get(a.d.scope, "s3").until == day(25)
          assert s.get(a.d.scope, "nope") == nil
        end

        test "CT6 finds the oldest of the same target, by claim, or by area and tag" do
          a = adapters()

          save_subs(a, [
            sub("s2", %{claim: "claim_1"}),
            sub("s1", %{claim: "claim_1"}),
            sub("a2", %{area: "regulations", tag: nil})
          ])

          same = &a.d.subscriptions.find_same(a.d.scope, "pedro", &1)
          assert same.(%{claim: "claim_1"}).id == "s2"
          assert same.(%{area: "regulations"}).id == "a2"
          assert same.(%{claim: "claim_2"}) == nil
        end

        test "CT6 removes the expired ones up to the very instant, and counts them" do
          a = adapters()

          save_subs(a, [
            sub("s1", %{claim: "claim_1"}, until: day(12)),
            sub("s2", %{claim: "claim_1"}, until: day(13))
          ])

          assert write(a, &a.d.subscriptions.remove_expired(&1, day(12))) == 1
          assert write(a, &a.d.subscriptions.remove_for_recipient(&1, "nobody")) == 0
          assert ids(a.d.subscriptions.for_claim(a.d.scope, "claim_1")) == ~w(s2)
        end

        test "CT6 reads inside a transaction what it wrote, and discards all of it when it fails" do
          a = adapters()
          s = a.d.subscriptions
          save_subs(a, [sub("s1", %{claim: "claim_1"}), sub("a1", %{area: "regulations"})])

          assert_raise RuntimeError, "boom", fn ->
            write(a, fn tx ->
              :ok = s.save(tx, sub("s2", %{claim: "claim_1"}))
              :ok = s.save(tx, sub("q1", query(0), recipient: "marta"))
              :ok = s.remove(tx, "s1")
              assert s.get(tx, "s2").id == "s2"
              assert ids(s.for_claim(tx, "claim_1")) == ~w(s2)
              assert ids(s.for_area(tx, "regulations")) == ~w(a1)
              assert ids(s.near_queries(tx, axis(0), 0.8)) == ~w(q1)
              assert ids(s.for_recipient(tx, "marta")) == ~w(q1)
              assert s.find_same(tx, "marta", query(1)).id == "q1"
              assert s.remove_for_recipient(tx, "pedro") == 2
              assert s.remove_expired(tx, day(28)) == 1
              raise "boom"
            end)
          end

          assert ids(s.for_recipient(a.d.scope, "pedro")) == ~w(s1 a1)
          assert s.for_recipient(a.d.scope, "marta") == []
        end

        test "CT6 keeps the subscriptions of each network apart" do
          a = adapters()
          s = a.d.subscriptions
          b = %{a | d: %{a.d | scope: other_scope(a)}}
          o = b.d.scope

          save_subs(a, [
            sub("s1", %{claim: "claim_1"}, until: day(11)),
            sub("a1", %{area: "regulations"}),
            sub("q1", query(0))
          ])

          assert s.get(o, "s1") == nil
          assert s.for_claim(o, "claim_1") == []
          assert s.for_area(o, "regulations") == []
          assert s.near_queries(o, axis(0), 0.8) == []
          assert s.for_recipient(o, "pedro") == []
          assert s.find_same(o, "pedro", %{claim: "claim_1"}) == nil

          write(b, fn tx ->
            :ok = s.remove(tx, "a1")
            assert s.remove_for_recipient(tx, "pedro") == 0
            assert s.remove_expired(tx, day(28)) == 0
          end)

          save_subs(b, [sub("s1", %{claim: "claim_2"})])

          assert ids(s.for_recipient(a.d.scope, "pedro")) == ~w(s1 a1 q1)
          assert s.get(a.d.scope, "s1").target == %{claim: "claim_1"}
        end
      end
    end
  end
end
