defmodule Tejente.Knowledge.Test.Contracts.StorageLedgerContract do
  @moduledoc false

  defmacro __using__(_opts) do
    quote location: :keep do
      import Tejente.Knowledge.Test.Contracts.Helpers

      describe "StorageLedger" do
        test "OR10 a file counts once, from before it is written until it is forgotten" do
          a = adapters()
          s = a.d.scope
          file = %{key: "vault_a", bytes: 60, upload: nil, part?: false}

          assert a.d.storage.limit(s) == nil
          assert a.d.storage.used(s, %{}, 60) == 0
          assert a.d.storage.reserve(s, file, 100, 60) == :ok
          assert a.d.storage.used(s, %{}, 60) == 60
          # the same content again takes no more, whatever is left
          assert a.d.storage.reserve(s, file, 100, 60) == :ok
          assert a.d.storage.reserve(s, %{file | key: "vault_b"}, 100, 60) == :full
          assert a.d.storage.used(s, %{}, 60) == 60
          assert a.d.storage.used(s, %{key: "vault_a"}, 60) == 0

          # a write that fails gives its place back; once kept, it does not
          :ok = a.d.storage.release(s, "vault_a")
          assert a.d.storage.used(s, %{}, 60) == 0
          assert a.d.storage.reserve(s, file, 100, 60) == :ok
          assert a.d.storage.pending(s, 0) == ["vault_a"]
          assert a.d.storage.pending(s, 60) == []
          :ok = a.d.storage.keep(s, file)
          assert a.d.storage.pending(s, 0) == []
          :ok = a.d.storage.release(s, "vault_a")
          assert a.d.storage.used(s, %{}, 60) == 60

          # a limit that went down takes nothing new, and what is there still fits
          assert a.d.storage.reserve(s, file, 10, 60) == :ok
          assert a.d.storage.reserve(s, %{file | key: "vault_c", bytes: 1}, 10, 60) == :full

          :ok = a.d.storage.forget(s, "vault_a")
          assert a.d.storage.used(s, %{}, 60) == 0
        end

        test "OR10 what another write of the same content released is noted again when it is kept" do
          a = adapters()
          s = a.d.scope
          file = %{key: "vault_a", bytes: 60, upload: nil, part?: false}
          assert a.d.storage.reserve(s, file, 100, 60) == :ok
          :ok = a.d.storage.release(s, "vault_a")
          :ok = a.d.storage.keep(s, file)
          assert a.d.storage.used(s, %{}, 60) == 60
        end

        test "OR10 the parts of an upload count while it lives, and not next to the file they make" do
          a = adapters()
          s = a.d.scope
          part = &%{key: "part:u:#{&1}", bytes: 40, upload: "u", part?: true}

          assert a.d.storage.reserve(s, part.(1), 100, 60) == :ok
          assert a.d.storage.reserve(s, part.(2), 100, 60) == :ok
          assert a.d.storage.reserve(s, part.(3), 100, 60) == :full
          # sent again it takes its own place
          assert a.d.storage.reserve(s, part.(2), 100, 60) == :ok
          assert a.d.storage.used(s, %{}, 60) == 80
          assert a.d.storage.used(s, %{upload: "u"}, 60) == 0

          # the file made of them takes their place, and gives it back when it fails
          file = %{key: "vault_a", bytes: 80, upload: "u", part?: false}
          assert a.d.storage.reserve(s, file, 100, 60) == :ok
          assert a.d.storage.used(s, %{}, 60) == 80
          :ok = a.d.storage.release(s, "vault_a")
          assert a.d.storage.used(s, %{}, 60) == 80
          assert a.d.storage.reserve(s, file, 100, 60) == :ok
          :ok = a.d.storage.keep(s, file)
          :ok = a.d.storage.forget_upload(s, "u")
          assert a.d.storage.used(s, %{}, 60) == 80
        end

        test "OR10 the parts nobody finished stop counting when their time ends" do
          a = adapters()
          s = a.d.scope
          part = %{key: "part:u:1", bytes: 40, upload: "u", part?: true}
          assert a.d.storage.reserve(s, part, 100, 60) == :ok
          assert a.d.storage.used(s, %{}, 60) == 40
          assert a.d.storage.used(s, %{}, 0) == 0
        end
      end
    end
  end
end
