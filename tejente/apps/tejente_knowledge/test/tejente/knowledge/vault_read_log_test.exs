defmodule Tejente.Knowledge.VaultReadLogTest do
  # CU36: a stored content that cannot be read leaves one warning, on the disk vault. Async false: it owns
  # the DiskVault configuration.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog
  import Tejente.Knowledge.Test.Fixture, only: [req: 0]

  alias Tejente.Knowledge.Claims.Application.Propose
  alias Tejente.Knowledge.Documents.Application.{CompleteUpload, Deposit, GetDocument}
  alias Tejente.Knowledge.History.Application.History
  alias Tejente.Knowledge.Ingest.Application.Ingest
  alias Tejente.Knowledge.Shared.Application.VaultRead
  alias Tejente.Knowledge.Shared.Infrastructure.DiskVault
  alias Tejente.Knowledge.Skills.Application.{Get, Publish}
  alias Tejente.Knowledge.Test.Fixture

  @content "The roof was checked."
  @upload "u" <> String.duplicate("e", 30)

  setup do
    dir = Path.join(System.tmp_dir!(), "vault-log-#{System.unique_integer([:positive])}")
    previous = Application.get_env(:tejente_knowledge, DiskVault)
    Application.put_env(:tejente_knowledge, DiskVault, dir: dir, key: :binary.copy(<<6>>, 32))

    on_exit(fn ->
      File.rm_rf!(dir)

      if previous,
        do: Application.put_env(:tejente_knowledge, DiskVault, previous),
        else: Application.delete_env(:tejente_knowledge, DiskVault)
    end)

    rule = %{file_type: "txt", keep: "P1Y", visibility: "internal"}

    areas =
      Enum.map(Fixture.areas(), fn
        %{id: "projects"} = a -> %{a | policy: %{a.policy | retention: [rule]}}
        a -> a
      end)

    w = Fixture.setup(areas: areas)
    %{d: %{w.d | vault: DiskVault}, network: Path.join(dir, "acme")}
  end

  defp sha(bytes), do: "sha256:" <> Base.encode16(:crypto.hash(:sha256, bytes), case: :lower)
  defp ref(bytes), do: "vault_" <> String.replace_prefix(sha(bytes), "sha256:", "")

  defp file, do: %{content: @content, name: "report.txt", media_type: "text/plain"}

  defp deposit(d) do
    {:ok, %{document_id: id}} =
      Deposit.run(d, "pedro", %{request_id: req(), area: "projects", title: "R", file: file()})

    id
  end

  # one byte changed: the file is there and does not authenticate
  defp damage(path) do
    bytes = File.read!(path)
    kept = binary_part(bytes, 0, byte_size(bytes) - 1)
    File.write!(path, kept <> <<Bitwise.bxor(:binary.last(bytes), 1)>>)
  end

  defp damage_content(network, content),
    do: damage(Path.join(network, ref(content) <> ".bin"))

  # exactly one line, with the reference and the reason, and nothing of the content or of who asked
  defp one_warning(log, label, reason \\ "cannot_open") do
    assert [_] = Regex.scan(~r/cannot be read: /, log)
    assert log =~ "vault file #{label} of network acme cannot be read: #{reason}"
    for hidden <- [@content, "report.txt", "pedro", "marta"], do: refute(log =~ hidden)
  end

  test "CU36 reading a damaged document warns once", %{d: d, network: network} do
    id = deposit(d)
    damage_content(network, @content)

    log =
      capture_log(fn ->
        assert {:error, %{code: :content_unavailable}} =
                 GetDocument.run(d, "pedro", %{document_id: id})
      end)

    one_warning(log, ref(@content))
  end

  test "CU36 a document whose content or record is gone warns once", %{d: d, network: network} do
    id = deposit(d)

    for extension <- [".bin", ".json"] do
      path = Path.join(network, ref(@content) <> extension)
      bytes = File.read!(path)
      File.rm!(path)

      for opts <- [%{}, %{content: :stream}] do
        log =
          capture_log(fn ->
            assert {:error, %{code: :content_unavailable}} =
                     GetDocument.run(d, "pedro", %{document_id: id}, opts)
          end)

        one_warning(log, ref(@content))
      end

      File.write!(path, bytes)
    end
  end

  test "CU36 ingest of a damaged or missing document warns once", %{d: d, network: network} do
    id = deposit(d)
    cmd = fn -> %{request_id: req(), area: "projects", document_id: id} end

    for break <- [&damage_content(network, &1), &File.rm!(Path.join(network, ref(&1) <> ".bin"))] do
      break.(@content)

      log =
        capture_log(fn ->
          assert {:error, %{code: :content_unavailable}} = Ingest.run(d, "pedro", cmd.())
        end)

      one_warning(log, ref(@content))
    end
  end

  test "CU36 the history of a damaged or missing copy warns once, of a healthy one never", %{
    d: d,
    network: network
  } do
    {:ok, proposed} =
      Propose.run(d, "marta", %{
        request_id: req(),
        type: :new,
        area: "projects",
        text: "The roof was checked",
        source: %{location: "drive://report.txt", file: file()}
      })

    ask = fn ->
      History.run(d, "marta", %{id: proposed[:claim_id] || proposed.id, open_source: true})
    end

    healthy = capture_log(fn -> assert {:ok, %{source: %{copy: true}}} = ask.() end)
    refute healthy =~ "cannot be read"

    for break <- [&damage_content(network, &1), &File.rm!(Path.join(network, ref(&1) <> ".bin"))] do
      break.(@content)
      log = capture_log(fn -> assert {:ok, %{source: %{copy: false}}} = ask.() end)
      one_warning(log, ref(@content))
    end
  end

  test "CU36 the damaged or missing package of a skill warns once", %{d: d, network: network} do
    zip = "PK-fake-zip"

    {:ok, _} =
      Publish.run(d, "pedro", %{
        request_id: req(),
        area: "projects",
        name: "review-plans",
        version: "1.0.0",
        notes: "First one",
        file: %{content: zip, name: "review-plans.zip", media_type: "application/zip"},
        confirm: true
      })

    for break <- [&damage_content(network, &1), &File.rm!(Path.join(network, ref(&1) <> ".bin"))] do
      break.(zip)

      log =
        capture_log(fn ->
          assert {:error, %{code: :content_unavailable}} =
                   Get.run(d, "pedro", %{area: "projects", name: "review-plans", version: "1.0.0"})
        end)

      one_warning(log, ref(zip))
    end
  end

  test "CU36 a damaged part of an upload warns once", %{d: d, network: network} do
    {:ok, handle} = d.vault.stage_open(d.scope, @upload, 1)
    {:ok, handle} = d.vault.stage_write(handle, @content)
    {:ok, _} = d.vault.stage_close(handle)
    damage(Path.join([network, ".stage", @upload, "1.part"]))

    log =
      capture_log(fn ->
        assert {:error, %{code: :content_unavailable}} =
                 CompleteUpload.run(d, "pedro", %{
                   request_id: "upload:" <> req(),
                   upload: @upload,
                   area: "projects",
                   title: "Report",
                   name: "report.txt",
                   media_type: "text/plain",
                   size: byte_size(@content),
                   sha256: sha(@content),
                   part_size: byte_size(@content)
                 })
      end)

    one_warning(log, "upload #{@upload} part 1")
  end

  # what the vault does not give whole because it is too big is not damaged
  test "CU36 a content that is kept and not given whole leaves no warning", %{d: d} do
    _ = deposit(d)
    log = capture_log(fn -> :ok = VaultRead.missing(d.vault, d.scope, ref(@content)) end)
    refute log =~ "cannot be read"
  end
end
