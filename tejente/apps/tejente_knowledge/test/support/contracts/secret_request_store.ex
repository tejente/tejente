defmodule Tejente.Knowledge.Test.Contracts.SecretRequestStoreContract do
  @moduledoc false

  # one contract, run against both adapters
  defmacro __using__(_opts) do
    # credo:disable-for-next-line Credo.Check.Refactor.LongQuoteBlocks
    quote location: :keep do
      import Tejente.Knowledge.Test.Contracts.Helpers

      alias Tejente.Knowledge.Secrets.Domain.SecretRequest

      describe "SecretRequestStore" do
        defp a_request_at(seconds), do: DateTime.add(~U[2026-12-10 10:00:00.000000Z], seconds)

        defp a_request(id, fields \\ []) do
          struct!(
            %SecretRequest{
              id: id,
              owner: "ana",
              owner_user_id: "u1",
              subject: "Router",
              recipient_email: "guest@example.com",
              pin_required: true,
              token_hash: :crypto.hash(:sha256, id),
              created_at: a_request_at(0),
              expires_at: a_request_at(3600)
            },
            fields
          )
        end

        defp sealed(text), do: %{ciphertext: "cipher-" <> text, iv: "iv-" <> text}

        test "OS24 finds a waiting request by its token hash and stores the first paste only" do
          a = adapters()
          write(a, &(:ok = a.d.secret_requests.insert(&1, a_request("r1"))))
          hash = :crypto.hash(:sha256, "r1")

          assert %SecretRequest{id: "r1", state: :waiting, pin_required: true} =
                   a.d.secret_requests.find(a.d.scope, hash, a_request_at(1))

          assert a.d.secret_requests.find(a.d.scope, hash, a_request_at(3600)) == nil
          assert a.d.secret_requests.find(a.d.scope, "other", a_request_at(1)) == nil

          write(a, fn tx ->
            assert a.d.secret_requests.paste(tx, "r1", sealed("a"), a_request_at(3600)) == :gone
            assert a.d.secret_requests.paste(tx, "r1", sealed("a"), a_request_at(1)) == :ok
            assert a.d.secret_requests.paste(tx, "r1", sealed("b"), a_request_at(2)) == :gone
          end)

          assert %{state: :pasted, ciphertext: "cipher-a", token_hash: nil} =
                   a.d.secret_requests.get(a.d.scope, "r1")

          assert a.d.secret_requests.find(a.d.scope, hash, a_request_at(1)) == nil
        end

        test "OS26 gives a pasted text to one caller and keeps nothing of it" do
          a = adapters()

          write(a, fn tx ->
            :ok = a.d.secret_requests.insert(tx, a_request("r1"))
            assert a.d.secret_requests.take(tx, "r1", a_request_at(1)) == :gone
            :ok = a.d.secret_requests.paste(tx, "r1", sealed("a"), a_request_at(1))
            assert a.d.secret_requests.take(tx, "r1", a_request_at(3600)) == :gone
            assert a.d.secret_requests.take(tx, "r1", a_request_at(2)) == {:ok, sealed("a")}
            assert a.d.secret_requests.take(tx, "r1", a_request_at(2)) == :gone
          end)

          assert %{state: :revealed, ciphertext: nil, iv: nil, token_hash: nil} =
                   a.d.secret_requests.get(a.d.scope, "r1")
        end

        test "OS27 closes a waiting or pasted request: cancelled before its date, expired after" do
          a = adapters()

          write(a, fn tx ->
            :ok = a.d.secret_requests.insert(tx, a_request("r1"))
            :ok = a.d.secret_requests.insert(tx, a_request("r2"))
            :ok = a.d.secret_requests.paste(tx, "r2", sealed("a"), a_request_at(1))
          end)

          assert a.d.secret_requests.due(a.d.scope, a_request_at(1)) == []
          assert a.d.secret_requests.due(a.d.scope, a_request_at(3600)) |> ids() == ~w(r1 r2)

          write(a, fn tx ->
            assert a.d.secret_requests.close(tx, "r1", :expired, a_request_at(1)) == :gone
            assert a.d.secret_requests.close(tx, "r1", :cancelled, a_request_at(3600)) == :gone
            assert a.d.secret_requests.close(tx, "r1", :cancelled, a_request_at(1)) == :ok
            assert a.d.secret_requests.close(tx, "r1", :cancelled, a_request_at(1)) == :gone
            assert a.d.secret_requests.close(tx, "r2", :expired, a_request_at(3600)) == :ok
          end)

          assert %{state: :cancelled, token_hash: nil} = a.d.secret_requests.get(a.d.scope, "r1")

          assert %{state: :expired, ciphertext: nil, iv: nil} =
                   a.d.secret_requests.get(a.d.scope, "r2")

          assert a.d.secret_requests.due(a.d.scope, a_request_at(3600)) == []
        end

        test "OS27 lists a requester's own, of the member and the account, in its network only" do
          a = adapters()

          write(a, fn tx ->
            :ok = a.d.secret_requests.insert(tx, a_request("r1"))
            :ok = a.d.secret_requests.insert(tx, a_request("r2", owner_user_id: "u2"))
            :ok = a.d.secret_requests.insert(tx, a_request("r3", owner: "marta"))
            :ok = a.d.secret_requests.insert(tx, a_request("r4"))
          end)

          assert a.d.secret_requests.list(a.d.scope, "ana", "u1") |> ids() == ~w(r4 r1)
          other = other_scope(a)
          assert a.d.secret_requests.list(other, "ana", "u1") == []
          assert a.d.secret_requests.get(other, "r1") == nil
        end
      end
    end
  end
end
