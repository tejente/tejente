defmodule Tejente.Knowledge.Test.Contracts.ExternalSystemStoreContract do
  @moduledoc false

  # one contract, run against both adapters
  defmacro __using__(_opts) do
    # credo:disable-for-next-line Credo.Check.Refactor.LongQuoteBlocks
    quote location: :keep do
      import Tejente.Knowledge.Test.Contracts.Helpers

      alias Tejente.Knowledge.ExternalSystems.Domain.{Endpoint, ExternalSystem}

      describe "SystemStore" do
        defp ext_at(seconds), do: DateTime.add(~U[2026-12-10 10:00:00.000000Z], seconds)

        defp ext_system(id, fields \\ []) do
          struct!(
            %ExternalSystem{
              id: id,
              name: "name " <> id,
              created_by: "marta",
              created_at: ext_at(0),
              draft: %Endpoint{
                url: "https://hooks.example.com/" <> id,
                secret: "whsec_c2VjcmV0",
                areas: :all
              }
            },
            fields
          )
        end

        defp ext_pin(id, fields \\ []) do
          Map.merge(
            %{
              id: id,
              system_id: "x1",
              requester: "marta",
              email: "marta@example.com",
              ip_hash: "ip1",
              salt: "salt-" <> id,
              pin_hash: "hash-" <> id,
              expires_at: ext_at(600),
              inserted_at: ext_at(0)
            },
            Map.new(fields)
          )
        end

        test "XS1 keeps a system whole, with the values in use and those that wait" do
          a = adapters()

          system =
            ext_system("x1",
              confirmed: %Endpoint{
                url: "https://old.example.com",
                secret: "whsec_b2xk",
                areas: ["projects", "regulations"]
              },
              draft: %Endpoint{
                url: "https://new.example.com",
                secret: "whsec_bmV3",
                areas: [],
                pin_at: ext_at(5)
              },
              last_test: %{result: :status, status: 500, at: ext_at(6)},
              tests: [ext_at(1), ext_at(2)],
              disabled: true
            )

          write(a, &(:ok = a.d.external_systems.insert(&1, system)))

          assert a.d.external_systems.get(a.d.scope, "x1") == system
          assert a.d.external_systems.get(a.d.scope, "nope") == nil
        end

        test "XS1 lists them in the order they were registered, and updates them" do
          a = adapters()

          write(a, fn tx ->
            :ok = a.d.external_systems.insert(tx, ext_system("x2"))
            :ok = a.d.external_systems.insert(tx, ext_system("x1"))
          end)

          updated = ext_system("x2", name: "other", draft: nil, confirmed: nil)
          write(a, &(:ok = a.d.external_systems.update(&1, updated)))

          assert [^updated, %{id: "x1"}] = a.d.external_systems.list(a.d.scope)
        end

        test "XS4 takes attempts of the live PIN of who asked for it, up to the maximum" do
          a = adapters()
          write(a, &(:ok = a.d.external_systems.add_pin(&1, ext_pin("p1"))))

          claim = fn requester, now ->
            write(a, &a.d.external_systems.claim_attempt(&1, "x1", requester, now, 2))
          end

          assert claim.("ana", ext_at(1)) == :error

          assert {:ok, %{id: "p1", salt: "salt-p1", pin_hash: "hash-p1"}} =
                   claim.("marta", ext_at(1))

          assert claim.("marta", ext_at(600)) == :error
          assert {:ok, _} = claim.("marta", ext_at(2))
          assert claim.("marta", ext_at(3)) == :error
        end

        test "XS4 a PIN used, retired or followed by another is over" do
          a = adapters()

          claim = fn ->
            write(a, &a.d.external_systems.claim_attempt(&1, "x1", "marta", ext_at(1), 5))
          end

          write(a, &(:ok = a.d.external_systems.add_pin(&1, ext_pin("p1"))))
          write(a, &(:ok = a.d.external_systems.add_pin(&1, ext_pin("p2"))))
          assert {:ok, %{id: "p2"}} = claim.()

          write(a, &(:ok = a.d.external_systems.use_pin(&1, "p2", ext_at(1))))
          assert claim.() == :error

          write(a, &(:ok = a.d.external_systems.add_pin(&1, ext_pin("p3"))))
          write(a, &(:ok = a.d.external_systems.retire_pins(&1, "x1", ext_at(1))))
          assert claim.() == :error
        end

        test "XS4 says whether a PIN of who asked for it can still be used" do
          a = adapters()

          live? = fn requester, now ->
            a.d.external_systems.live_pin?(a.d.scope, "x1", requester, now, 1)
          end

          refute live?.("marta", ext_at(1))
          write(a, &(:ok = a.d.external_systems.add_pin(&1, ext_pin("p1"))))

          assert live?.("marta", ext_at(1))
          refute live?.("ana", ext_at(1))
          refute live?.("marta", ext_at(600))

          write(
            a,
            &({:ok, _} = a.d.external_systems.claim_attempt(&1, "x1", "marta", ext_at(1), 1))
          )

          refute live?.("marta", ext_at(2))

          write(a, &(:ok = a.d.external_systems.add_pin(&1, ext_pin("p2"))))
          write(a, &(:ok = a.d.external_systems.retire_pins(&1, "x1", ext_at(1))))
          refute live?.("marta", ext_at(2))
        end

        test "XS4 counts PINs by system, address and IP, and forgets the old ones" do
          a = adapters()

          write(a, fn tx ->
            :ok = a.d.external_systems.add_pin(tx, ext_pin("p1", inserted_at: ext_at(-100)))

            :ok =
              a.d.external_systems.add_pin(
                tx,
                ext_pin("p2", system_id: "x2", email: "ana@example.com")
              )
          end)

          count = fn by, value, since ->
            a.d.external_systems.count_pins(a.d.scope, by, value, since)
          end

          assert count.(:system, "x1", ext_at(-200)) == 1
          assert count.(:email, "marta@example.com", ext_at(-50)) == 0
          assert count.(:ip, "ip1", ext_at(-200)) == 2

          write(a, &(:ok = a.d.external_systems.purge_pins(&1, ext_at(-50))))
          assert count.(:ip, "ip1", ext_at(-200)) == 1
        end

        test "XS10 keeps the history of each system, the latest first" do
          a = adapters()

          entry = fn id, system, action ->
            %{id: id, system_id: system, action: action, actor: "marta", at: ext_at(0)}
          end

          write(a, fn tx ->
            :ok = a.d.external_systems.log(tx, entry.("h1", "x1", :registered))
            :ok = a.d.external_systems.log(tx, entry.("h2", "x2", :registered))
            :ok = a.d.external_systems.log(tx, entry.("h3", "x1", :confirmed))
          end)

          assert a.d.external_systems.history(a.d.scope, "x1") ==
                   [entry.("h3", "x1", :confirmed), entry.("h1", "x1", :registered)]
        end
      end
    end
  end
end
