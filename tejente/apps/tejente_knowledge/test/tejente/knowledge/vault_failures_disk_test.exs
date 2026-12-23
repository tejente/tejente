defmodule Tejente.Knowledge.VaultFailuresDiskTest do
  # CU33 and CU35 on the disk vault, with failures that do not depend on who runs the tests (a folder or a
  # file in the wrong place, a writer that fails). Async false: it owns the DiskVault configuration.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog
  import Tejente.Knowledge.Test.Fixture, only: [req: 0]

  alias Tejente.Knowledge.Claims.Application.Propose
  alias Tejente.Knowledge.Documents.Application.{CompleteUpload, Deposit, GetDocument}
  alias Tejente.Knowledge.Ingest.Application.Ingest
  alias Tejente.Knowledge.Shared.Infrastructure.DiskVault
  alias Tejente.Knowledge.Test.{Fixture, ScriptedVault}

  @content "The roof was checked."
  @upload "u" <> String.duplicate("d", 30)

  setup do
    dir = Path.join(System.tmp_dir!(), "vault-fail-#{System.unique_integer([:positive])}")
    previous = Application.get_env(:tejente_knowledge, DiskVault)
    config = [dir: dir, key: :binary.copy(<<6>>, 32)]
    Application.put_env(:tejente_knowledge, DiskVault, config)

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
    %{d: %{w.d | vault: DiskVault}, network: Path.join(dir, "acme"), config: config}
  end

  defp sha(bytes), do: "sha256:" <> Base.encode16(:crypto.hash(:sha256, bytes), case: :lower)
  defp ref(bytes), do: "vault_" <> String.replace_prefix(sha(bytes), "sha256:", "")

  defp file, do: %{content: @content, name: "report.txt", media_type: "text/plain"}

  defp deposit(d),
    do:
      Deposit.run(d, "pedro", %{
        request_id: req(),
        area: "projects",
        title: "Report",
        text: @content
      })

  defp ingest(d),
    do:
      Ingest.run(d, "pedro", %{
        request_id: req(),
        area: "projects",
        extract: false,
        source: %{location: "drive://report.txt", file: file()}
      })

  defp propose(d),
    do:
      Propose.run(d, "marta", %{
        request_id: req(),
        type: :new,
        area: "projects",
        text: "The roof was checked",
        source: %{location: "drive://report.txt", file: file()}
      })

  defp stage(d, content) do
    {:ok, handle} = d.vault.stage_open(d.scope, @upload, 1)
    {:ok, handle} = d.vault.stage_write(handle, content)
    d.vault.stage_close(handle)
  end

  defp complete(d),
    do:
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

  defp written(d),
    do: {
      d.documents.list(d.scope, %{}),
      d.claims.list(d.scope, %{}),
      d.events.read(d.scope, %{})
    }

  # every file under the network's folder, hidden ones too
  defp files(network),
    do:
      network
      |> Path.join("**")
      |> Path.wildcard(match_dot: true)
      |> Enum.filter(&File.regular?/1)

  defp folder_in_place_of(path) do
    File.rm!(path)
    File.mkdir_p!(Path.join(path, "x"))
  end

  describe "the disk vault cannot write (CU33)" do
    test "CU33 a file where the folder of the network must go answers vault_unavailable and records nothing",
         %{d: d, network: network} do
      File.mkdir_p!(Path.dirname(network))
      File.write!(network, "not a folder")
      before = written(d)

      log =
        capture_log(fn ->
          for run <- [&deposit/1, &ingest/1, &propose/1] do
            assert {:error, %{code: :vault_unavailable}} = run.(d)
          end
        end)

      assert written(d) == before
      assert log =~ "could not be written"
      refute log =~ @content

      File.rm!(network)
      assert {:ok, _} = deposit(d)
    end

    test "CU33 a content that cannot take its name leaves no temporary file", %{
      d: d,
      network: network
    } do
      File.mkdir_p!(Path.join([network, ref(@content) <> ".bin", "x"]))

      capture_log(fn ->
        assert {:error, %{code: :vault_unavailable}} = deposit(d)
      end)

      assert files(network) == []
    end

    test "CU33 a full disk at the content or at its record leaves nothing half written", %{
      d: d,
      network: network,
      config: config
    } do
      for failing <- [1, 2] do
        counter = :counters.new(1, [])

        write = fn io, data ->
          :counters.add(counter, 1, 1)

          if :counters.get(counter, 1) == failing,
            do: {:error, :enospc},
            else: :file.write(io, data)
        end

        Application.put_env(:tejente_knowledge, DiskVault, config ++ [write: write])

        capture_log(fn ->
          assert {:error, %{code: :vault_unavailable}} = deposit(d)
        end)

        assert files(network) == []
      end
    end

    test "CU33 a file of blocks and a part answer an error too, with nothing left", %{
      d: d,
      network: network
    } do
      part = Path.join([network, ".stage", @upload, "1.part"])
      File.mkdir_p!(Path.join(part, "x"))

      capture_log(fn -> assert {:error, _} = stage(d, @content) end)
      assert files(network) == []

      File.rm_rf!(network)
      File.mkdir_p!(Path.dirname(network))
      File.write!(network, "not a folder")

      capture_log(fn ->
        assert {:error, _} = d.vault.stage_open(d.scope, @upload, 1)

        assert {:error, _} =
                 d.vault.put_stream(d.scope, [@content], meta(), sha(@content))
      end)
    end
  end

  defp meta,
    do: %{
      name: "report.txt",
      media_type: "text/plain",
      area: "projects",
      visibility: "internal",
      retain_until: nil
    }

  describe "the disk vault cannot read (CU35)" do
    # `before` happens between the opening of the file and the reading of its bytes
    defp unreadable(d, id, before \\ fn -> :ok end) do
      broken =
        ScriptedVault.script(d,
          read: fn stream ->
            Stream.flat_map([:file], fn _ ->
              before.()
              Enum.to_list(stream)
            end)
          end
        )

      assert {:error, %{code: :content_unavailable, message: message}} =
               GetDocument.run(broken, "pedro", %{document_id: id})

      assert message =~ "try again"
      assert d.documents.get(d.scope, id).downloads == []
    end

    test "CU35 a text shredded between the opening and the read counts no download", %{d: d} do
      {:ok, %{document_id: id}} = deposit(d)
      unreadable(d, id, fn -> :ok = d.vault.shred(d.scope, ref(@content)) end)
    end

    test "CU35 a file of blocks shredded between the opening and the read counts no download", %{
      d: d
    } do
      {:ok, _} = stage(d, @content)
      {:ok, %{document_id: id}} = complete(d)
      unreadable(d, id, fn -> :ok = d.vault.shred(d.scope, ref(@content)) end)
    end

    test "CU35 a content or a record that cannot be read counts no download", %{
      d: d,
      network: network
    } do
      {:ok, %{document_id: id}} = deposit(d)
      folder_in_place_of(Path.join(network, ref(@content) <> ".bin"))
      unreadable(d, id)

      folder_in_place_of(Path.join(network, ref(@content) <> ".json"))
      unreadable(d, id)
    end

    test "CU35 a part gone between its opening and its read raises the error of the vault", %{
      d: d,
      network: network
    } do
      {:ok, _} = stage(d, @content)
      stream = d.vault.stage_stream(d.scope, @upload, 1)
      File.rm!(Path.join([network, ".stage", @upload, "1.part"]))

      error =
        assert_raise Tejente.Knowledge.Shared.Domain.VaultReadError, fn -> Enum.join(stream) end

      assert Exception.message(error) =~ "cannot be opened"
    end
  end
end
