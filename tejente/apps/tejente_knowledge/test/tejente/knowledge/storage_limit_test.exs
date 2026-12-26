defmodule Tejente.Knowledge.StorageLimitTest do
  # OR10, OR11 (ADR-121): a network with a limit of storage takes no file past it, whichever way it comes.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Claims.Application.Propose

  alias Tejente.Knowledge.Documents.Application.{
    CompleteUpload,
    Deposit,
    GetStorage,
    RetireDocument
  }

  alias Tejente.Knowledge.Ingest.Application.Ingest
  alias Tejente.Knowledge.Shared.Application.Storage
  alias Tejente.Knowledge.Test.InMemory.{Clock, Env, StorageLedger}

  # a text of 60 bytes fits once
  @limit 100
  @upload "u" <> String.duplicate("a", 30)

  defmodule BrokenVault do
    @moduledoc false
    def put(_scope, _content, _meta), do: {:error, :no_space}
    def exists?(_scope, _ref), do: false
  end

  defp world(limit \\ @limit) do
    w = setup()
    if limit, do: StorageLedger.limit(w.d.scope, limit)
    w
  end

  defp text(letter, size \\ 60), do: String.duplicate(letter, size)
  defp file(content), do: %{content: content, name: "a.txt", media_type: "text/plain"}
  defp sha(bytes), do: "sha256:" <> Base.encode16(:crypto.hash(:sha256, bytes), case: :lower)

  defp deposit(w, content, extra \\ %{}) do
    cmd = %{request_id: req(), area: "projects", title: "A", file: file(content)}
    Deposit.run(w.d, "pedro", Map.merge(cmd, extra))
  end

  defp used(w), do: elem(GetStorage.run(w.d), 1)

  # everything a file could leave behind
  defp left(w) do
    net = Env.net(w.d.scope)

    {net.vault, net.storage, length(w.d.documents.list(w.d.scope, %{})),
     length(w.d.events.read(w.d.scope, %{}))}
  end

  defp refused(w, fun) do
    before = left(w)
    assert {:error, %{code: :storage_full, message: message}} = fun.()
    assert left(w) == before
    message
  end

  test "OR10 a file that does not fit is refused by every way in and leaves nothing" do
    w = world()
    assert {:ok, _} = deposit(w, text("a"))
    message = refused(w, fn -> deposit(w, text("b")) end)
    # nobody learns how much there is of what they cannot see (ADR-071)
    refute message =~ "60"

    refused(w, fn ->
      Deposit.run(w.d, "pedro", %{
        request_id: req(),
        area: "projects",
        title: "T",
        text: text("c")
      })
    end)

    refused(w, fn ->
      Ingest.run(w.d, "ana", %{
        request_id: req(),
        area: "projects",
        mode: :hybrid,
        source: %{location: "drive://q.txt", file: file(text("d"))}
      })
    end)

    refused(w, fn ->
      Propose.run(
        w.d,
        "ana",
        cmd(
          area: "projects",
          text: "The office opens at nine.",
          source: %{location: "drive://p.txt", file: file(text("e"))}
        )
      )
    end)

    refused(w, fn ->
      Deposit.prepare(w.d, "pedro", %{
        area: "projects",
        name: "a.txt",
        media_type: "text/plain",
        size: 60,
        sha256: sha(text("f"))
      })
    end)
  end

  test "OR10 the same content again fits, and a new version counts what is new" do
    w = world()
    {:ok, %{document_id: id}} = deposit(w, text("a"))
    assert {:ok, %{document_id: ^id, existing: true}} = deposit(w, text("a"))
    assert used(w) == %{used: 60, limit: @limit}
    assert {:ok, %{version: 2}} = deposit(w, text("b", 40), %{document_id: id})
    assert used(w).used == 100
  end

  test "OR10 retiring a document gives its room back" do
    w = world()
    {:ok, %{document_id: id}} = deposit(w, text("a"))
    refused(w, fn -> deposit(w, text("b")) end)
    {:ok, _} = RetireDocument.run(w.d, "pedro", %{request_id: req(), document_id: id})
    assert used(w).used == 0
    assert {:ok, _} = deposit(w, text("b"))
  end

  test "OR10 a write the vault refuses gives its room back" do
    w = world()

    assert {:error, %{code: :vault_unavailable}} =
             deposit(%{w | d: %{w.d | vault: BrokenVault}}, text("a"))

    assert used(w).used == 0
  end

  test "OR10 what a server that died left pending is settled by the next file" do
    w = world()
    entry = &%{key: "vault_" <> &1, bytes: 60, upload: nil, part?: false}
    :ok = w.d.storage.reserve(w.d.scope, entry.("lost"), @limit, 60)
    refused(w, fn -> deposit(w, text("a")) end)
    Clock.advance_days(w.env, 1)
    assert {:ok, _} = deposit(w, text("a"))
    assert used(w).used == 60
  end

  test "OR10 parts count before the file is whole, and the file takes their place" do
    w = world()
    bytes = text("a", 40) <> text("b", 40)

    for {part, n} <- [{text("a", 40), 1}, {text("b", 40), 2}] do
      :ok = Storage.part(w.d, @upload, n, byte_size(part))
      {:ok, handle} = w.d.vault.stage_open(w.d.scope, @upload, n)
      {:ok, handle} = w.d.vault.stage_write(handle, part)
      {:ok, _} = w.d.vault.stage_close(handle)
    end

    assert used(w).used == 80
    refused(w, fn -> deposit(w, text("c", 30)) end)
    assert {:error, %{code: :storage_full}} = Storage.part(w.d, "another", 1, 30)

    assert {:ok, _} =
             CompleteUpload.run(
               w.d,
               "pedro",
               %{
                 request_id: "upload:" <> req(),
                 upload: @upload,
                 area: "projects",
                 title: "Big",
                 name: "big.bin",
                 media_type: "application/octet-stream",
                 size: 80,
                 sha256: sha(bytes),
                 part_size: 40
               },
               %{key: "muse"}
             )

    assert used(w).used == 80
    assert Enum.all?(Env.net(w.d.scope).storage, fn {_, e} -> not e.part? end)
  end

  test "OR11 a network with no limit notes nothing" do
    w = world(nil)
    assert {:ok, _} = deposit(w, text("a", 5000))
    assert :ok = Storage.part(w.d, @upload, 1, 5000)
    assert Env.net(w.d.scope).storage == %{}
    assert GetStorage.run(w.d) == {:ok, nil}
  end
end
