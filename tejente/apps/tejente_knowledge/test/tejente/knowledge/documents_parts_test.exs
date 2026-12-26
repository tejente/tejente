defmodule Tejente.Knowledge.DocumentsPartsTest do
  # CU18..CU25 (ADR-092): a file that arrives in parts becomes one document, and is read as a stream.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Documents.Application.{
    CompleteUpload,
    Deposit,
    ExpireDocuments,
    GetDocument
  }

  alias Tejente.Knowledge.Ingest.Application.Ingest
  alias Tejente.Knowledge.Test.InMemory.Vault

  @upload "u" <> String.duplicate("a", 30)
  @bytes "0123456789abcdefghijklmnopqrstuvwxyz-0123456789"
  @part 20

  defp sha(bytes), do: "sha256:" <> Base.encode16(:crypto.hash(:sha256, bytes), case: :lower)

  defp stage(w, n, bytes, upload \\ @upload) do
    {:ok, handle} = w.d.vault.stage_open(w.d.scope, upload, n)
    {:ok, handle} = w.d.vault.stage_write(handle, bytes)
    {:ok, _} = w.d.vault.stage_close(handle)
  end

  defp stage_all(w, bytes \\ @bytes, upload \\ @upload) do
    bytes
    |> :binary.bin_to_list()
    |> Enum.chunk_every(@part)
    |> Enum.with_index(1)
    |> Enum.each(fn {part, n} -> stage(w, n, :erlang.list_to_binary(part), upload) end)
  end

  defp complete(w, actor, extra \\ [], bytes \\ @bytes) do
    cmd =
      Map.merge(
        %{
          request_id: "upload:" <> req(),
          upload: @upload,
          area: "projects",
          title: "Big",
          name: "big.bin",
          media_type: "application/octet-stream",
          size: byte_size(bytes),
          sha256: sha(bytes),
          part_size: @part
        },
        Map.new(extra)
      )

    CompleteUpload.run(w.d, actor, cmd, %{key: "muse"})
  end

  defp read(w, actor, id) do
    {:ok, got} =
      GetDocument.run(w.d, actor, %{document_id: id}, %{key: "claude", content: :stream})

    {got, Enum.join(got.stream)}
  end

  test "CU19 parts become one document with the hash that was announced, and it is read back whole" do
    w = setup()
    stage_all(w)

    assert {:ok, %{document_id: id, version: 1, sha256: hash, existing: false}} =
             complete(w, "pedro")

    assert hash == sha(@bytes)
    assert {got, @bytes} = read(w, "pedro", id)
    assert got.size == byte_size(@bytes)
    assert got.name == "big.bin"
    # the parts are gone once the file is kept
    assert Vault.staged(w.d.scope) == %{}
    assert Enum.count(event_types(w), &(&1 == "DocumentDeposited")) == 1
    assert Enum.count(event_types(w), &(&1 == "DocumentDownloaded")) == 1
  end

  test "CU19 a part not sent is refused naming it, and a part of another size too" do
    w = setup()
    stage(w, 1, binary_part(@bytes, 0, @part))
    stage(w, 3, binary_part(@bytes, 2 * @part, byte_size(@bytes) - 2 * @part))

    assert {:error, %{code: :parts_missing, message: message}} = complete(w, "pedro")
    assert message =~ "2"
    refute message =~ "1, 3"

    stage(w, 2, "short")
    assert {:error, %{code: :part_size_mismatch, message: message}} = complete(w, "pedro")
    assert message =~ "Part 2" and message =~ "#{@part}"
    assert Vault.files(w.d.scope) == %{}
  end

  test "CU19 a file that is not the announced hash stores nothing and keeps the parts to correct one" do
    w = setup()
    stage_all(w)
    stage(w, 2, String.duplicate("x", @part))

    assert {:error, %{code: :hash_mismatch}} = complete(w, "pedro")
    assert Vault.files(w.d.scope) == %{}
    assert event_types(w) == []
    assert Map.keys(Vault.staged(w.d.scope)) == [@upload]

    # the same part again, as it should be: a part may be sent again
    stage(w, 2, binary_part(@bytes, @part, @part))
    assert {:ok, %{sha256: hash}} = complete(w, "pedro")
    assert hash == sha(@bytes)
  end

  test "CU19 parts reordered or repeated are not the file announced" do
    w = setup()

    {one, two, three} =
      {binary_part(@bytes, 0, 20), binary_part(@bytes, 20, 20), binary_part(@bytes, 40, 7)}

    stage(w, 1, two)
    stage(w, 2, one)
    stage(w, 3, three)
    assert {:error, %{code: :hash_mismatch}} = complete(w, "pedro")

    stage(w, 1, one)
    stage(w, 2, one)
    assert {:error, %{code: :hash_mismatch}} = complete(w, "pedro")
    assert event_types(w) == []
  end

  test "CU19 completing twice leaves one document, and the repeat answers the same one" do
    w = setup()
    stage_all(w)
    request = "upload:" <> req()

    assert {:ok, %{document_id: id} = first} = complete(w, "pedro", request_id: request)
    assert {:ok, ^first} = complete(w, "pedro", request_id: request)

    assert {:ok, %{documents: [%{document_id: ^id}]}} =
             Tejente.Knowledge.Documents.Application.ListDocuments.run(w.d, "pedro", %{}, %{
               key: "k"
             })

    assert Enum.count(event_types(w), &(&1 == "DocumentDeposited")) == 1

    # the same file again, as another request, is the same document
    stage_all(w)
    assert {:ok, %{document_id: ^id, existing: true}} = complete(w, "pedro")
  end

  test "CU19 a new version by parts and recipients work as in a deposit" do
    w = setup()

    {:ok, %{document_id: id}} =
      Deposit.run(w.d, "pedro", %{request_id: req(), area: "projects", title: "T", text: "v1"})

    stage_all(w)

    assert {:ok, %{document_id: ^id, version: 2}} =
             complete(w, "pedro", document_id: id, share_with: ["ana"])

    assert {_, @bytes} = read(w, "ana", id)
  end

  test "CU24 the area, the permission and the limit are checked when the file is completed" do
    w = setup()
    stage_all(w)

    # ana is neither the depositor nor the owner: she cannot add a version
    {:ok, %{document_id: id}} =
      Deposit.run(w.d, "pedro", %{request_id: req(), area: "projects", title: "T", text: "v1"})

    assert {:error, %{code: code}} = complete(w, "ana", document_id: id)
    assert code in [:forbidden, :not_found]
    assert Vault.staged(w.d.scope) |> Map.keys() == [@upload]

    small = %{w | d: %{w.d | config: Map.put(w.d.config, :custody_max_bytes, 10)}}
    assert {:error, %{code: :file_too_large}} = complete(small, "pedro")
    assert map_size(Vault.files(w.d.scope)) == 1
    assert Enum.count(event_types(w), &(&1 == "DocumentDeposited")) == 1
  end

  test "CU23 the parts of an upload nobody completed are removed when the process of custody runs" do
    w = setup()
    stage_all(w)
    assert {:ok, %{retired: []}} = ExpireDocuments.run(w.d)
    # not old enough: kept
    assert Map.keys(Vault.staged(w.d.scope)) == [@upload]

    Tejente.Knowledge.Test.InMemory.Clock.advance_days(w.env, 1)
    assert {:ok, %{retired: [], staged: [@upload]}} = ExpireDocuments.run(w.d)
    assert Vault.staged(w.d.scope) == %{}
  end

  alias Tejente.Knowledge.Test.InMemory.UploadClaims

  defp documents(w), do: w.d.documents.list(w.d.scope, %{})

  test "CU31 while another holds the claim of an upload, completing it is refused and nothing changes" do
    w = setup()
    stage_all(w)
    assert UploadClaims.acquire(w.d.scope, @upload, "another server", 60)

    assert {:error, %{code: :completing}} = complete(w, "pedro")
    assert documents(w) == []
    assert Map.keys(Vault.staged(w.d.scope)) == [@upload]
  end

  test "CU31 a claim left behind ends, and the upload can then be completed" do
    w = setup()
    stage_all(w)
    assert UploadClaims.acquire(w.d.scope, @upload, "a server that died", 60)
    Tejente.Knowledge.Test.InMemory.Clock.advance_days(w.env, 1)

    assert {:ok, %{version: 1}} = complete(w, "pedro")
    assert UploadClaims.held(w.d.scope, @upload) == nil
  end

  test "CU31 the claim is given up when a completion fails" do
    w = setup()
    stage(w, 1, "only the first part.")

    assert {:error, %{code: :parts_missing}} = complete(w, "pedro")
    assert UploadClaims.held(w.d.scope, @upload) == nil
  end

  defmodule TakenOver do
    @moduledoc "A vault where, while the file is sealed, the claim ends and another server takes it."
    alias Tejente.Knowledge.Test.InMemory.{Env, UploadClaims, Vault}

    def put_stream(scope, source, meta, fingerprint) do
      for {upload, {holder, _}} <- Env.net(scope).claims_held do
        :ok = UploadClaims.release(scope, upload, holder)
        true = UploadClaims.acquire(scope, upload, "the new owner", 60)
      end

      Vault.put_stream(scope, source, meta, fingerprint)
    end

    defdelegate stage_parts(scope, upload), to: Vault
    defdelegate stage_stream(scope, upload, number), to: Vault
    defdelegate stage_drop(scope, upload), to: Vault
    defdelegate stage_bind(scope, upload, document_id), to: Vault
    defdelegate exists?(scope, ref), to: Vault
  end

  test "CU31 a completion that lost its claim makes no document and leaves the parts to the new owner" do
    w = setup()
    stage_all(w)
    taken = %{w | d: %{w.d | vault: TakenOver}}

    assert {:error, %{code: :completing}} = complete(taken, "pedro")
    assert documents(w) == []
    assert Map.keys(Vault.staged(w.d.scope)) == [@upload]
    assert {"the new owner", _} = UploadClaims.held(w.d.scope, @upload)
    assert event_types(w) == []
  end

  test "AD9 retiring a document removes the parts of an upload of a new version of it" do
    w = setup()

    {:ok, %{document_id: id}} =
      Deposit.run(w.d, "pedro", %{request_id: req(), area: "projects", title: "P", text: "v1"})

    stage_all(w)
    :ok = w.d.vault.stage_bind(w.d.scope, @upload, id)

    assert {:ok, _} =
             Tejente.Knowledge.Documents.Application.RetireDocument.run(w.d, "pedro", %{
               request_id: req(),
               document_id: id
             })

    assert Vault.staged(w.d.scope) == %{}
  end

  test "CU21 a download is a stream of the stored file, recorded once, and an inline read does not need the file" do
    w = setup()

    {:ok, %{document_id: id}} =
      Deposit.run(w.d, "pedro", %{request_id: req(), area: "projects", title: "P", text: "hello"})

    assert {%{size: 5, stream: stream}, "hello"} = read(w, "pedro", id)
    assert is_function(stream) or is_struct(stream) or is_list(stream)
    assert Enum.count(event_types(w), &(&1 == "DocumentDownloaded")) == 1

    # text comes inline as before
    assert {:ok, %{text: "hello"}} =
             GetDocument.run(w.d, "pedro", %{document_id: id}, %{key: "k"})
  end

  test "CU25 ingest of a document above what ingest reads is refused naming the limit" do
    w = setup()

    {:ok, %{document_id: id}} =
      Deposit.run(w.d, "pedro", %{
        request_id: req(),
        area: "projects",
        title: "P",
        text: "# A text longer than ten bytes\n"
      })

    tight = %{w | d: %{w.d | config: Map.put(w.d.config, :ingest_max_bytes, 10)}}

    assert {:error, %{code: :file_too_large, message: message}} =
             Ingest.run(tight.d, "pedro", %{request_id: req(), area: "projects", document_id: id})

    assert message =~ "10 bytes"
    assert message =~ "ingest"
  end
end
