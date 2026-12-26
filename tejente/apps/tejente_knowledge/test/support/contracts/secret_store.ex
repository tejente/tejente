defmodule Tejente.Knowledge.Test.Contracts.SecretStoreContract do
  @moduledoc false

  # one contract, run against both adapters
  defmacro __using__(_opts) do
    # credo:disable-for-next-line Credo.Check.Refactor.LongQuoteBlocks
    quote location: :keep do
      import Tejente.Knowledge.Test.Contracts.Helpers

      alias Tejente.Knowledge.Secrets.Domain.Secret

      describe "SecretStore" do
        defp secret_at(seconds), do: DateTime.add(~U[2026-12-10 10:00:00.000000Z], seconds)

        defp secret(id, fields \\ []) do
          struct!(
            %Secret{
              id: id,
              owner: "ana",
              owner_user_id: "u1",
              subject: "Wifi",
              recipient_email: "guest@example.com",
              token_hash: :crypto.hash(:sha256, id),
              ciphertext: "cipher-" <> id,
              iv: "iv-" <> id,
              created_at: secret_at(0),
              expires_at: secret_at(3600)
            },
            fields
          )
        end

        defp secret_pin(id, fields \\ []) do
          Map.merge(
            %{
              id: id,
              secret_id: "s1",
              email: "guest@example.com",
              ip_hash: "ip1",
              salt: "salt-" <> id,
              pin_hash: "hash-" <> id,
              expires_at: secret_at(600),
              inserted_at: secret_at(0)
            },
            Map.new(fields)
          )
        end

        defp audit_entry(id, owner, secret_id, action) do
          %{
            id: id,
            secret_id: secret_id,
            owner: owner,
            kind: :send,
            action: action,
            actor: nil,
            channel: "web",
            recipient_email: nil,
            subject: "Wifi",
            depositor_email: nil,
            depositor_verified: nil,
            at: secret_at(0)
          }
        end

        test "OS5 finds a pending secret by the hash of its token only while it lasts" do
          a = adapters()
          write(a, &(:ok = a.d.secrets.insert(&1, secret("s1"))))
          hash = :crypto.hash(:sha256, "s1")

          assert %Secret{id: "s1", ciphertext: "cipher-s1", state: :pending} =
                   a.d.secrets.find(a.d.scope, hash, secret_at(1))

          assert a.d.secrets.find(a.d.scope, hash, secret_at(3600)) == nil
          assert a.d.secrets.find(a.d.scope, "other", secret_at(1)) == nil
          assert a.d.secrets.get(a.d.scope, "nope") == nil
          assert a.d.secrets.get(a.d.scope, "s1").subject == "Wifi"
        end

        test "OS5 gives the content to one caller and keeps nothing that reads it" do
          a = adapters()
          write(a, &(:ok = a.d.secrets.insert(&1, secret("s1"))))

          write(a, fn tx ->
            assert a.d.secrets.take(tx, "s1", secret_at(1)) ==
                     {:ok, %{ciphertext: "cipher-s1", iv: "iv-s1"}}

            assert a.d.secrets.take(tx, "s1", secret_at(2)) == :gone
          end)

          assert %{state: :collected, ciphertext: nil, iv: nil, token_hash: nil} =
                   a.d.secrets.get(a.d.scope, "s1")
        end

        test "OS10 cancels before the date and expires from it on, never the other way" do
          a = adapters()

          write(a, fn tx ->
            :ok = a.d.secrets.insert(tx, secret("s1"))
            :ok = a.d.secrets.insert(tx, secret("s2"))
          end)

          assert a.d.secrets.due(a.d.scope, secret_at(1)) == []
          assert a.d.secrets.due(a.d.scope, secret_at(3600)) |> ids() == ~w(s1 s2)

          write(a, fn tx ->
            assert a.d.secrets.close(tx, "s1", :expired, secret_at(1)) == :gone
            assert a.d.secrets.close(tx, "s1", :cancelled, secret_at(3600)) == :gone
            assert a.d.secrets.close(tx, "s1", :cancelled, secret_at(1)) == :ok
            assert a.d.secrets.close(tx, "s1", :cancelled, secret_at(1)) == :gone
            assert a.d.secrets.close(tx, "s2", :expired, secret_at(3600)) == :ok
          end)

          assert %{state: :cancelled, ciphertext: nil, token_hash: nil} =
                   a.d.secrets.get(a.d.scope, "s1")

          assert %{state: :expired, iv: nil} = a.d.secrets.get(a.d.scope, "s2")
          assert a.d.secrets.list(a.d.scope, "ana") |> ids() == ~w(s2 s1)
          assert a.d.secrets.list(a.d.scope, "marta") == []
        end

        test "OS7 counts attempts of the live PIN, which a new one and its use replace" do
          a = adapters()

          write(a, fn tx ->
            :ok = a.d.secrets.insert(tx, secret("s1"))
            assert a.d.secrets.claim_attempt(tx, "s1", secret_at(1), 2) == :error
            :ok = a.d.secrets.add_pin(tx, secret_pin("p1"))
            :ok = a.d.secrets.add_pin(tx, secret_pin("p2", inserted_at: secret_at(10)))

            for _ <- 1..2 do
              assert {:ok, %{id: "p2", salt: "salt-p2", pin_hash: "hash-p2"}} =
                       a.d.secrets.claim_attempt(tx, "s1", secret_at(11), 2)
            end

            assert a.d.secrets.claim_attempt(tx, "s1", secret_at(11), 2) == :error
            :ok = a.d.secrets.add_pin(tx, secret_pin("p3"))
            assert a.d.secrets.claim_attempt(tx, "s1", secret_at(600), 2) == :error
            :ok = a.d.secrets.use_pin(tx, "p3", secret_at(1))
            assert a.d.secrets.claim_attempt(tx, "s1", secret_at(1), 2) == :error
          end)
        end

        test "OS8 counts PINs by secret, address and IP, and purges only those of closed secrets" do
          a = adapters()

          write(a, fn tx ->
            :ok = a.d.secrets.insert(tx, secret("s1"))
            :ok = a.d.secrets.add_pin(tx, secret_pin("p1"))
            :ok = a.d.secrets.add_pin(tx, secret_pin("p2", secret_id: "gone", ip_hash: "ip2"))
          end)

          count = &a.d.secrets.count_pins(a.d.scope, &1, &2, secret_at(&3))
          assert count.(:secret, "s1", 0) == 1
          assert count.(:email, "guest@example.com", 0) == 2
          assert count.(:ip, "ip2", 0) == 1
          assert count.(:email, "guest@example.com", 1) == 0

          write(a, &(:ok = a.d.secrets.purge_pins(&1, secret_at(60))))
          assert count.(:secret, "s1", 0) == 1
          assert count.(:secret, "gone", 0) == 0
        end

        defp audit_page(limit, before \\ nil), do: %{limit: limit, before: before}

        test "OS12 gives the audit newest first, all or of one sender, and of its network only" do
          a = adapters()
          later = %{audit_entry("a0", "ana", "s1", :opened) | at: secret_at(1)}

          # not written in the order they are read
          write(a, fn tx ->
            :ok = a.d.secrets.log(tx, audit_entry("a2", "marta", "s2", :created))
            :ok = a.d.secrets.log(tx, later)
            :ok = a.d.secrets.log(tx, audit_entry("a1", "ana", "s1", :created))
            :ok = a.d.secrets.log(tx, audit_entry("a3", "ana", "s1", :opened))
          end)

          read = &(a.d.secrets.audit(a.d.scope, &1, &2) |> ids())
          assert read.(:all, audit_page(10)) == ~w(a0 a3 a2 a1)
          assert read.({:owner, "ana"}, audit_page(10)) == ~w(a0 a3 a1)
          assert read.(:all, audit_page(2)) == ~w(a0 a3)

          # after a line of the same instant: neither lost nor repeated
          assert read.(:all, audit_page(2, {secret_at(0), "a3"})) == ~w(a2 a1)
          assert read.({:owner, "ana"}, audit_page(10, {secret_at(0), "a3"})) == ~w(a1)
          assert read.(:all, audit_page(10, {secret_at(1), "a0"})) == ~w(a3 a2 a1)
          assert read.(:all, audit_page(10, {secret_at(0), "a1"})) == []

          assert a.d.secrets.audit_total(a.d.scope, :all) == 4
          assert a.d.secrets.audit_total(a.d.scope, {:owner, "ana"}) == 3
          assert a.d.secrets.count_audit(a.d.scope, "s1", :opened) == 2
          assert a.d.secrets.count_audit(a.d.scope, "s1", :collected) == 0

          other = other_scope(a)
          assert a.d.secrets.audit(other, :all, audit_page(10)) == []
          assert a.d.secrets.audit_total(other, :all) == 0
          assert a.d.secrets.get(other, "s1") == nil
          assert a.d.secrets.list(other, "ana") == []
        end
      end
    end
  end
end
