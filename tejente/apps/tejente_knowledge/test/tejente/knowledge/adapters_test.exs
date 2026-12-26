defmodule Tejente.Knowledge.AdaptersTest do
  # Vault, document reader and notifier (AD1–AD3).
  # The adapters read their configuration from the application env. No other async module writes or reads
  # DiskVault's or WebhookNotifier's, and the tests of one module run one after another.
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Shared.Domain.Scope
  alias Tejente.Knowledge.Shared.Infrastructure.{DiskVault, TextReader, WebhookNotifier}

  @key :binary.copy(<<1>>, 32)

  defp meta(extra \\ %{}),
    do:
      Map.merge(
        %{
          name: "a.txt",
          media_type: "text/plain",
          area: "a",
          visibility: "internal",
          retain_until: nil
        },
        extra
      )

  describe "disk vault" do
    setup do
      dir = Path.join(System.tmp_dir!(), "vault-#{System.unique_integer([:positive])}")
      previous = Application.get_env(:tejente_knowledge, DiskVault)
      Application.put_env(:tejente_knowledge, DiskVault, dir: dir, key: @key)

      on_exit(fn ->
        File.rm_rf!(dir)

        if previous,
          do: Application.put_env(:tejente_knowledge, DiskVault, previous),
          else: Application.delete_env(:tejente_knowledge, DiskVault)
      end)

      %{dir: dir, scope: Scope.new("acme"), other: Scope.new("globex")}
    end

    defp files(dir, scope),
      do:
        dir
        |> Path.join(scope.network_id)
        |> File.ls()
        |> then(fn
          {:ok, f} -> f
          _ -> []
        end)

    test "AD1 returns what was stored and writes nothing readable", %{dir: dir, scope: scope} do
      {:ok, %{ref: ref, fingerprint: fingerprint}} =
        DiskVault.put(scope, "secret contract text", meta())

      assert ref == "vault_" <> String.slice(fingerprint, 7..-1//1)

      assert %{
               content: "secret contract text",
               meta: %{media_type: "text/plain", fingerprint: ^fingerprint}
             } = DiskVault.get(scope, ref)

      for file <- files(dir, scope),
          do: refute(File.read!(Path.join([dir, scope.network_id, file])) =~ "secret contract")
    end

    test "AD1 stores the same content once and never shortens its retention", %{
      dir: dir,
      scope: scope
    } do
      {:ok, long} = DiskVault.put(scope, "x", meta(%{retain_until: ~U[2030-01-01 00:00:00Z]}))
      {:ok, short} = DiskVault.put(scope, "x", meta(%{retain_until: ~U[2027-01-01 00:00:00Z]}))

      assert short.ref == long.ref
      assert length(files(dir, scope)) == 2
      assert DiskVault.list_expired(scope, ~U[2028-01-01 00:00:00Z]) == []
      assert DiskVault.list_expired(scope, ~U[2031-01-01 00:00:00Z]) == [long.ref]
    end

    test "AD1 cannot be read with another key, or after one file is swapped for another", %{
      dir: dir,
      scope: scope
    } do
      {:ok, a} = DiskVault.put(scope, "one", meta())
      {:ok, b} = DiskVault.put(scope, "two", meta())

      Application.put_env(:tejente_knowledge, DiskVault, dir: dir, key: :binary.copy(<<2>>, 32))

      assert_raise Tejente.Knowledge.Shared.Domain.VaultReadError, ~r/cannot be opened/, fn ->
        DiskVault.get(scope, a.ref)
      end

      Application.put_env(:tejente_knowledge, DiskVault, dir: dir, key: @key)

      File.cp!(
        Path.join([dir, scope.network_id, b.ref <> ".bin"]),
        Path.join([dir, scope.network_id, a.ref <> ".bin"])
      )

      assert_raise Tejente.Knowledge.Shared.Domain.VaultReadError, ~r/cannot be opened/, fn ->
        DiskVault.get(scope, a.ref)
      end
    end

    test "AD1 shred makes a file unreadable, and refs cannot leave the folder", %{
      dir: dir,
      scope: scope
    } do
      {:ok, %{ref: ref}} = DiskVault.put(scope, "x", meta())
      :ok = DiskVault.shred(scope, ref)

      assert DiskVault.get(scope, ref) == nil
      assert files(dir, scope) == []
      assert DiskVault.get(scope, "vault_../../etc/passwd") == nil
    end

    test "AD1 a network reads only its own files, and purge removes them all", %{
      dir: dir,
      scope: scope,
      other: other
    } do
      {:ok, %{ref: ref}} = DiskVault.put(scope, "acme only", meta())
      {:ok, _} = DiskVault.put(other, "globex only", meta())

      assert DiskVault.get(other, ref) == nil
      :ok = DiskVault.purge(scope)
      assert files(dir, scope) == []
      assert length(files(dir, other)) == 2
    end
  end

  describe "text reader" do
    test "AD2 splits at headings of any level" do
      assert {:ok, sections} =
               TextReader.read("intro\r\n# One\nfirst\n\n### Two\nsecond", "text/markdown")

      assert sections == [
               %{text: "intro"},
               %{title: "One", text: "first"},
               %{title: "Two", text: "second"}
             ]
    end

    test "AD2 refuses other formats and bytes that are not text" do
      assert {:error, {:unsupported_media_type, "application/pdf"}} =
               TextReader.read("x", "application/pdf")

      assert {:error, :not_text} = TextReader.read(<<0xFF, 0xFE, 0xFD>>, "text/plain")
    end
  end

  describe "notifier" do
    @notice %{
      subject: "1 update",
      items: [
        %{
          summary: "claim_1 changed",
          event: %{
            id: "e",
            type: "VersionApproved",
            at: ~U[1970-01-01 00:00:00Z],
            actor: "x",
            stream: "claim:claim_1",
            data: %{previous_text: "hidden text"}
          }
        }
      ]
    }

    setup do
      on_exit(fn -> Application.delete_env(:tejente_knowledge, WebhookNotifier) end)
      %{scope: Scope.new("acme")}
    end

    test "AD3 posts the summaries to the webhook, never the event data", %{scope: scope} do
      test = self()
      send = fn url, body -> send(test, {:post, url, body}) && {:ok, 200} end

      Application.put_env(:tejente_knowledge, WebhookNotifier,
        url: "https://hooks.example/tejente",
        send: send
      )

      assert :ok = WebhookNotifier.deliver(scope, "role:x", @notice)
      assert_received {:post, "https://hooks.example/tejente", body}

      assert %{
               "recipient" => "role:x",
               "items" => [%{"summary" => "claim_1 changed", "event" => "VersionApproved"}]
             } = JSON.decode!(body)

      refute body =~ "hidden text"
    end

    test "AD3 fails when the webhook does, so the notice is retried", %{scope: scope} do
      Application.put_env(:tejente_knowledge, WebhookNotifier,
        url: "https://x",
        send: fn _, _ -> {:ok, 500} end
      )

      assert {:error, {:webhook_status, 500}} = WebhookNotifier.deliver(scope, "a", @notice)
    end

    test "AD3 writes to the log without a webhook", %{scope: scope} do
      log =
        ExUnit.CaptureLog.capture_log(fn ->
          assert :ok = WebhookNotifier.deliver(scope, "marta", @notice)
        end)

      assert log =~ "claim_1 changed"
    end
  end
end
