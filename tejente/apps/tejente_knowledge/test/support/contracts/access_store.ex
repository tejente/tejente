defmodule Tejente.Knowledge.Test.Contracts.AccessStoreContract do
  @moduledoc false

  defmacro __using__(_opts) do
    quote location: :keep do
      import Tejente.Knowledge.Test.Contracts.Helpers

      describe "AccessStore requests" do
        test "CT2 gives back the request it was given, whole, and nil for one it does not hold" do
          a = adapters()

          full =
            access_request("r1",
              agent: %{id: "k1", name: "claude"},
              until: day(30),
              state: :approved,
              decided_by: "luis",
              decided_at: day(3),
              decision_reason: "Fine.",
              grant_id: "g1",
              history: [%{at: day(1), by: "pedro", kind: :requested}]
            )

          write(a, &(:ok = a.d.access_requests.save_request(&1, full)))

          assert same_instants(a.d.access_requests.get_request(a.d.scope, "r1")) ==
                   same_instants(full)

          assert a.d.access_requests.get_request(a.d.scope, "nope") == nil
        end

        test "CT2 lists requests in creation order by areas, requester and states" do
          a = adapters()

          write(a, fn tx ->
            for r <- [
                  access_request("r1", area: "regulations", requester: "pedro"),
                  access_request("r2", area: "projects", requester: "pedro", state: :approved),
                  access_request("r3", area: "regulations", requester: "rosa", state: :rejected),
                  access_request("r4", area: "building", requester: "pedro")
                ],
                do: :ok = a.d.access_requests.save_request(tx, r)
          end)

          list = &(a.d.access_requests.list_requests(a.d.scope, &1) |> ids())
          assert list.(%{}) == ~w(r1 r2 r3 r4)
          assert list.(%{areas: nil, requester: nil, states: nil}) == ~w(r1 r2 r3 r4)
          assert list.(%{areas: ["regulations"]}) == ~w(r1 r3)
          assert list.(%{requester: "pedro"}) == ~w(r1 r2 r4)
          assert list.(%{states: [:pending, :rejected]}) == ~w(r1 r3 r4)

          assert list.(%{
                   areas: ["regulations", "projects"],
                   requester: "pedro",
                   states: [:approved]
                 }) == ~w(r2)

          assert list.(%{areas: []}) == []
          assert list.(%{states: []}) == []
        end

        test "CT2 replaces a request on save, keeping its place and moving it between states" do
          a = adapters()

          write(a, fn tx ->
            for {id, who} <- [{"r1", "pedro"}, {"r2", "rosa"}],
                do: :ok = a.d.access_requests.save_request(tx, access_request(id, requester: who))
          end)

          write(
            a,
            &(:ok = a.d.access_requests.save_request(&1, access_request("r1", state: :approved)))
          )

          assert a.d.access_requests.list_requests(a.d.scope, %{states: [:pending]}) |> ids() ==
                   ~w(r2)

          assert a.d.access_requests.list_requests(a.d.scope, %{}) |> ids() == ~w(r1 r2)
        end
      end

      describe "AccessStore one open request" do
        test "CT2 refuses a second open request of the same person for the same area, and discards the transaction" do
          a = adapters()
          write(a, &(:ok = a.d.access_requests.save_request(&1, access_request("r1"))))

          assert_raise_any = fn fun ->
            try do
              fun.()
              :saved
            rescue
              _ -> :refused
            end
          end

          assert assert_raise_any.(fn ->
                   write(a, fn tx ->
                     :ok =
                       a.d.access_requests.save_request(
                         tx,
                         access_request("r0", requester: "rosa")
                       )

                     :ok = a.d.access_requests.save_request(tx, access_request("r2"))
                   end)
                 end) == :refused

          assert a.d.access_requests.list_requests(a.d.scope, %{}) |> ids() == ~w(r1)

          # another person, another area, or one that is no longer open are not a second open request
          write(a, fn tx ->
            :ok = a.d.access_requests.save_request(tx, access_request("r3", requester: "rosa"))
            :ok = a.d.access_requests.save_request(tx, access_request("r4", area: "projects"))
            :ok = a.d.access_requests.save_request(tx, access_request("r5", state: :approved))
            :ok = a.d.access_requests.save_request(tx, access_request("r1", state: :approved))
            :ok = a.d.access_requests.save_request(tx, access_request("r6"))
          end)

          assert a.d.access_requests.list_requests(a.d.scope, %{states: [:pending]}) |> ids() ==
                   ~w(r3 r4 r6)
        end
      end

      describe "AccessStore grants" do
        test "CT2 gives back the grant it was given, whole, and nil for one it does not hold" do
          a = adapters()

          full =
            access_grant("g1",
              until: day(30),
              reason: "For the audit.",
              closed_by: "luis",
              closed_at: day(5),
              close_reason: "Done.",
              state: :closed
            )

          write(a, &(:ok = a.d.access_requests.save_grant(&1, full)))

          assert same_instants(a.d.access_requests.get_grant(a.d.scope, "g1")) ==
                   same_instants(full)

          assert a.d.access_requests.get_grant(a.d.scope, "nope") == nil
        end

        test "CT2 lists grants in creation order by beneficiary and states, and replaces on save" do
          a = adapters()

          write(a, fn tx ->
            for g <- [
                  access_grant("g1", beneficiary: "pedro"),
                  access_grant("g2", beneficiary: "rosa"),
                  access_grant("g3", beneficiary: "pedro", state: :closed)
                ],
                do: :ok = a.d.access_requests.save_grant(tx, g)
          end)

          list = &(a.d.access_requests.list_grants(a.d.scope, &1) |> ids())
          assert list.(%{}) == ~w(g1 g2 g3)
          assert list.(%{beneficiary: nil, states: nil}) == ~w(g1 g2 g3)
          assert list.(%{beneficiary: "pedro"}) == ~w(g1 g3)
          assert list.(%{states: [:active]}) == ~w(g1 g2)
          assert list.(%{beneficiary: "pedro", states: [:closed]}) == ~w(g3)
          assert list.(%{states: []}) == []

          write(
            a,
            &(:ok =
                a.d.access_requests.save_grant(
                  &1,
                  access_grant("g1", beneficiary: "pedro", state: :closed)
                ))
          )

          assert list.(%{states: [:active]}) == ~w(g2)
          assert list.(%{}) == ~w(g1 g2 g3)
        end
      end

      describe "AccessStore transactions and networks" do
        test "CT2 discards what a failed transaction saved" do
          a = adapters()
          write(a, &(:ok = a.d.access_requests.save_request(&1, access_request("r1"))))

          assert_raise RuntimeError, "boom", fn ->
            a.d.uow.in_area(a.d.scope, "regulations", fn tx ->
              :ok = a.d.access_requests.save_request(tx, access_request("r1", state: :approved))
              :ok = a.d.access_requests.save_request(tx, access_request("r2"))
              :ok = a.d.access_requests.save_grant(tx, access_grant("g1"))
              assert a.d.access_requests.get_request(tx, "r1").state == :approved
              raise "boom"
            end)
          end

          assert a.d.access_requests.list_requests(a.d.scope, %{}) |> Enum.map(&{&1.id, &1.state}) ==
                   [{"r1", :pending}]

          assert a.d.access_requests.list_grants(a.d.scope, %{}) == []
        end

        test "CT2 keeps the requests and grants of each network apart" do
          a = adapters()
          other = other_scope(a)

          write(a, fn tx ->
            :ok = a.d.access_requests.save_request(tx, access_request("r1"))
            :ok = a.d.access_requests.save_grant(tx, access_grant("g1"))
          end)

          assert a.d.access_requests.get_request(other, "r1") == nil
          assert a.d.access_requests.get_grant(other, "g1") == nil
          assert a.d.access_requests.list_requests(other, %{}) == []
          assert a.d.access_requests.list_grants(other, %{}) == []
        end
      end
    end
  end
end
