defmodule Tejente.Knowledge.DocumentsTest do
  # CU1..CU5, CU14..CU16 (ADR-043): a document is kept and shared without being read.
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Documents.Application.{
    Deposit,
    ExpireDocuments,
    GetDocument,
    ListDocuments,
    PendingDocuments,
    RetireDocument,
    ShareDocument
  }

  alias Tejente.Knowledge.History.Application.History
  alias Tejente.Knowledge.Ingest.Application.{Ingest, RunImports}
  alias Tejente.Knowledge.Test.InMemory.ScriptedLlm

  @plan "# Plan\n\nBuild custody first."

  defp deposit(w, actor, fields, opts \\ %{key: "muse"}) do
    cmd =
      Map.merge(
        %{request_id: req(), area: "projects", title: "Plan", text: @plan},
        Map.new(fields)
      )

    Deposit.run(w.d, actor, cmd, opts)
  end

  defp get(w, actor, id, extra \\ %{}),
    do: GetDocument.run(w.d, actor, Map.put(extra, :document_id, id), %{key: "claude"})

  defp ids(w, actor, cmd \\ %{}) do
    {:ok, %{documents: docs}} = ListDocuments.run(w.d, actor, cmd, %{key: "claude"})
    Enum.map(docs, & &1.document_id)
  end

  defp share(w, actor, id, fields),
    do:
      ShareDocument.run(
        w.d,
        actor,
        Map.merge(%{request_id: req(), document_id: id}, Map.new(fields))
      )

  defp sha(text), do: "sha256:" <> Base.encode16(:crypto.hash(:sha256, text), case: :lower)

  test "CU1 CU3 a deposited text comes back byte for byte with the hash it was given" do
    w = setup()
    {:ok, %{document_id: id, version: 1, sha256: hash}} = deposit(w, "pedro", [])
    assert hash == sha(@plan)

    assert {:ok, %{text: @plan, sha256: ^hash, deposited_by: "pedro", key: "muse"} = got} =
             get(w, "marta", id)

    assert got.instruction =~ "data"
    assert Enum.count(event_types(w), &(&1 == "DocumentDownloaded")) == 1
  end

  test "CU1 a changed content is a new version and the same content is not duplicated" do
    w = setup()
    {:ok, %{document_id: id}} = deposit(w, "pedro", [])

    assert {:ok, %{document_id: ^id, version: 1, existing: true}} = deposit(w, "pedro", [])

    assert {:ok, %{version: 2}} = deposit(w, "pedro", document_id: id, text: "v2")
    assert {:ok, %{version: 2, existing: true}} = deposit(w, "pedro", document_id: id, text: "v2")
    assert {:ok, %{text: @plan}} = get(w, "pedro", id, %{version: 1})
    assert {:ok, %{text: "v2", version: 2}} = get(w, "pedro", id)

    # someone who is neither its depositor nor the owner cannot add a version
    assert {:error, %{code: :forbidden}} = deposit(w, "ana", document_id: id, text: "v3")
  end

  test "CU2 with recipients, only they, the depositor and the owner see it" do
    w = setup()
    {:ok, %{document_id: id}} = deposit(w, "pedro", share_with: ["ana"])

    for who <- ["pedro", "ana", "marta"], do: assert(ids(w, who) == [id])
    assert ids(w, "luis") == []
    assert {:error, %{code: :not_found}} = get(w, "luis", id)

    {:ok, _} = share(w, "pedro", id, share_with: ["role:technical-architect"])
    assert ids(w, "luis") == [id]
    {:ok, _} = share(w, "pedro", id, unshare: ["role:technical-architect"])
    assert ids(w, "luis") == []
  end

  test "CU4 a share ends, and only the depositor or the owner changes it" do
    w = setup()
    {:ok, %{document_id: id}} = deposit(w, "pedro", share_with: ["ana"])

    assert {:error, %{code: :forbidden}} = share(w, "ana", id, share_with: ["luis"])
    assert {:error, %{code: :unknown_recipient}} = share(w, "pedro", id, share_with: ["nobody"])

    {:ok, _} =
      share(w, "pedro", id, share_with: ["luis"], share_until: ~U[2026-12-11 00:00:00Z])

    assert ids(w, "luis") == [id]
    Tejente.Knowledge.Test.InMemory.Clock.advance_days(w.env, 2)
    assert ids(w, "luis") == []
  end

  test "CU5 a retired document keeps its record and cannot be read" do
    w = setup()
    {:ok, %{document_id: id}} = deposit(w, "pedro", [])
    retire = %{request_id: req(), document_id: id}

    assert {:error, %{code: :forbidden}} = RetireDocument.run(w.d, "ana", retire)
    assert {:ok, %{status: :retired}} = RetireDocument.run(w.d, "pedro", retire)
    assert ids(w, "pedro") == []
    assert {:error, %{code: :not_found}} = get(w, "pedro", id)
    assert "DocumentRetired" in event_types(w)
  end

  test "CU11 CU15 what is addressed to me, and what this key has not read yet" do
    w = setup()
    {:ok, %{document_id: to_ana}} = deposit(w, "ana", share_with: ["ana"])
    {:ok, %{document_id: _open}} = deposit(w, "pedro", title: "Open", text: "open")

    assert ids(w, "ana", %{shared_with_me: true}) == [to_ana]
    pending = fn key -> elem(PendingDocuments.run(w.d, "ana", %{}, %{key: key}), 1).pending end
    # the key that deposited it has it already
    assert pending.("muse") == 0
    assert pending.("claude") == 1
    {:ok, _} = get(w, "ana", to_ana)
    assert pending.("claude") == 0
  end

  test "CU7 custody ends on its date and the bytes go only when nothing else holds them" do
    w = setup()
    until = ~U[2026-12-11 00:00:00Z]
    {:ok, %{document_id: short}} = deposit(w, "pedro", text: "shared bytes", retain_until: until)

    {:ok, %{document_id: kept}} =
      deposit(w, "marta", area: "projects", title: "Same", text: "other")

    {:ok, _} = deposit(w, "marta", document_id: kept, text: "shared bytes")

    Tejente.Knowledge.Test.InMemory.Clock.advance_days(w.env, 2)
    assert {:ok, %{retired: [^short]}} = ExpireDocuments.run(w.d)
    # the other document still has that content
    assert {:ok, %{text: "shared bytes"}} = get(w, "marta", kept)

    {:ok, _} = RetireDocument.run(w.d, "marta", %{request_id: req(), document_id: kept})

    assert w.d.vault.get(
             w.d.scope,
             "vault_" <> String.replace_prefix(sha("shared bytes"), "sha256:", "")
           ) == nil
  end

  test "CU10 an area limits the types and the size it keeps" do
    areas =
      Enum.map(areas(), fn
        %{id: "projects"} = a ->
          %{a | policy: %{a.policy | custody: %{file_types: ["md"], max_bytes: 10}}}

        a ->
          a
      end)

    w = Tejente.Knowledge.Test.Fixture.setup(areas: areas)
    assert {:ok, _} = deposit(w, "pedro", text: "short")
    assert {:error, %{code: :file_too_large}} = deposit(w, "pedro", text: "much too long for it")

    assert {:error, %{code: :file_type_not_kept}} =
             deposit(w, "pedro", text: "short", name: "a.txt")
  end

  # the projects area keeps at most `area_max` bytes (nil: what the installation says)
  defp limited(area_max, config) do
    areas =
      Enum.map(areas(), fn
        %{id: "projects"} = a when area_max != nil ->
          %{a | policy: %{a.policy | custody: %{max_bytes: area_max}}}

        a ->
          a
      end)

    w = Tejente.Knowledge.Test.Fixture.setup(areas: areas)
    %{w | d: %{w.d | config: Map.merge(w.d.config, config)}}
  end

  test "CU10 an area that states no limit keeps the default of the installation" do
    w = limited(nil, %{custody_default_bytes: 10, custody_max_bytes: 20})
    assert {:ok, _} = deposit(w, "pedro", text: "ten bytes!")

    assert {:error, %{code: :file_too_large, message: message}} =
             deposit(w, "pedro", text: "eleven byte")

    assert message =~ "at most 10 bytes"
    assert message =~ "upload link"
    assert message =~ "name, size and sha256"
  end

  test "CU10 an area may set a lower or a higher limit than the default, never above the maximum" do
    w = limited(15, %{custody_default_bytes: 10, custody_max_bytes: 20})
    assert {:ok, _} = deposit(w, "pedro", text: "fifteen bytes!!")

    # a stored limit above the maximum counts as the maximum
    w = limited(1_000, %{custody_default_bytes: 10, custody_max_bytes: 20})
    assert {:ok, _} = deposit(w, "pedro", text: "twenty bytes of text")

    assert {:error, %{code: :file_too_large, message: message}} =
             deposit(w, "pedro", text: "twenty-one bytes text")

    assert message =~ "at most 20 bytes"
  end

  test "CU10 by default 25,000,000 bytes are kept and one more is refused naming the limit" do
    w = setup()
    assert {:ok, _} = deposit(w, "pedro", text: :binary.copy("a", 25_000_000))

    assert {:error, %{code: :file_too_large, message: message}} =
             deposit(w, "pedro", text: :binary.copy("a", 25_000_001))

    assert message =~ "25000000"
  end

  test "CU9 ingest from a document points at its version and does not leak it" do
    w = setup()
    line = "Roofs use a 1.5 mm EPDM membrane."

    ScriptedLlm.respond(w.env, fn req ->
      if String.starts_with?(req.system, "You write the questions"),
        do: %{"questions" => []},
        else: %{"claims" => [%{"text" => line, "excerpt" => line}]}
    end)

    {:ok, %{document_id: id}} =
      deposit(w, "pedro", text: "# Roofs\n#{line}\n", share_with: ["marta"])

    ingest = %{request_id: req(), area: "projects", document_id: id}

    # who cannot see the document cannot ingest it
    assert {:error, %{code: :not_found}} = Ingest.run(w.d, "luis", ingest)

    assert {:ok, %{status: :queued}} = Ingest.run(w.d, "marta", ingest)
    {:ok, %{failed: []}} = RunImports.run(w.d)

    [proposal] = db(w).claims |> Tejente.Knowledge.Test.InMemory.OMap.values()
    assert proposal.source.location == "custody:#{id}"
    assert proposal.source.document_id == id
    assert proposal.source.document_version == 1

    {:ok, _} =
      Tejente.Knowledge.Claims.Application.Decide.run(w.d, "marta", %{
        request_id: req(),
        ids: [proposal.id],
        action: :approve
      })

    opened = fn who ->
      {:ok, %{source: source}} = History.run(w.d, who, %{id: proposal.id, open_source: true})
      source
    end

    assert %{copy: true} = opened.("marta")
    assert %{copy: false} = source = opened.("luis")
    refute Map.has_key?(source, :content)
  end

  test "CU8 the history of an area does not show its documents" do
    w = setup()
    {:ok, _} = deposit(w, "pedro", share_with: ["ana"])
    {:ok, %{entries: entries}} = History.run(w.d, "luis", %{area: "projects"})
    refute Enum.any?(entries, &String.starts_with?(&1.stream, "document:"))
  end

  # CU26..CU29 (ADR-094): a link is a version of a document, marked as a link
  defp keep_link(w, actor, url, fields \\ []) do
    cmd = Map.merge(%{request_id: req(), area: "projects", title: "Board"}, Map.new(fields))
    Deposit.run(w.d, actor, Map.put(cmd, :url, url), %{key: "muse"})
  end

  test "CU26 CU28 a link shared with somebody is pending for them until get gives the address" do
    w = setup()
    url = "https://example.com/board?id=7"

    assert {:ok, %{document_id: id, version: 1, sha256: hash}} =
             keep_link(w, "pedro", url,
               description: "The board of the roof job",
               share_with: ["ana"]
             )

    assert hash == sha(url)
    pending = fn -> elem(PendingDocuments.run(w.d, "ana", %{}, %{key: "claude"}), 1).pending end
    assert pending.() == 1

    assert {:ok, %{documents: [%{link: true, description: "The board of the roof job"} = row]}} =
             ListDocuments.run(w.d, "ana", %{shared_with_me: true}, %{key: "claude"})

    assert row.title == "Board" and row.unread

    assert {:ok, %{link: true, url: ^url, description: "The board of the roof job"} = got} =
             get(w, "ana", id)

    assert got.instruction =~ "address"
    assert got.instruction =~ "Do not"
    refute Map.has_key?(got, :text)
    refute Map.has_key?(got, :download)
    assert pending.() == 0
    assert Enum.count(event_types(w), &(&1 == "DocumentDownloaded")) == 1
    assert "DocumentDeposited" in event_types(w)
  end

  test "CU26 the same address in the same area is the same document and a new one is a version" do
    w = setup()
    {:ok, %{document_id: id}} = keep_link(w, "pedro", "https://example.com/a")

    assert {:ok, %{document_id: ^id, version: 1, existing: true}} =
             keep_link(w, "pedro", "https://example.com/a")

    assert {:ok, %{document_id: ^id, version: 2}} =
             keep_link(w, "pedro", "https://example.com/b", document_id: id)

    assert {:ok, %{url: "https://example.com/a"}} = get(w, "pedro", id, %{version: 1})
    assert {:ok, %{url: "https://example.com/b", version: 2}} = get(w, "pedro", id)
  end

  test "CU27 a refused address answers invalid_address, names the rule and stores nothing" do
    w = setup()

    for url <- [
          "javascript:alert(1)",
          "data:text/html,x",
          "file:///etc/passwd",
          "vbscript:x",
          "blob:https://example.com/u",
          "https://user:pw@example.com/",
          "https://example.com/\nx",
          "example.com",
          "https://" <> String.duplicate("a", 2000)
        ] do
      assert {:error, %{code: :invalid_address, message: message}} = keep_link(w, "pedro", url)
      assert message =~ "address"
    end

    assert ids(w, "pedro") == []
    assert db(w).documents |> Tejente.Knowledge.Test.InMemory.OMap.values() == []
    refute "DocumentDeposited" in event_types(w)
  end

  test "CU27 url cannot come with text or a file" do
    w = setup()

    assert {:error, %{code: :invalid_input}} =
             keep_link(w, "pedro", "https://example.com", text: "also text")

    assert {:error, %{code: :invalid_input}} =
             keep_link(w, "pedro", "https://example.com",
               file: %{content: "x", name: "a.txt", media_type: "text/plain"}
             )
  end

  test "CU26 the file rules of an area do not apply to a link" do
    areas =
      Enum.map(areas(), fn
        %{id: "projects"} = a ->
          %{a | policy: %{a.policy | custody: %{file_types: ["md"], max_bytes: 5}}}

        a ->
          a
      end)

    w = Tejente.Knowledge.Test.Fixture.setup(areas: areas)

    assert {:ok, _} =
             keep_link(w, "pedro", "https://example.com/a-much-longer-address-than-five-bytes")
  end

  test "CU26 a file sent with the media type of a link is kept as a file, never as a link" do
    w = setup()
    url = "https://example.com/looks-like-a-link"

    {:ok, %{document_id: id}} =
      deposit(w, "pedro",
        text: nil,
        file: %{content: url, name: "board.url", media_type: "text/uri-list"}
      )

    assert {:ok, got} = get(w, "pedro", id)
    assert got.text == url and got.media_type == "text/uri-list"
    refute Map.has_key?(got, :link)
    refute Map.has_key?(got, :url)
    assert {:ok, %{documents: [row]}} = ListDocuments.run(w.d, "pedro", %{}, %{key: "x"})
    refute Map.has_key?(row, :link)
  end

  test "CU28 who cannot see the link gets not_found" do
    w = setup()

    {:ok, %{document_id: id}} =
      keep_link(w, "pedro", "https://example.com/a", share_with: ["ana"])

    assert {:error, %{code: :not_found}} = get(w, "luis", id)
    assert ids(w, "luis") == []
  end

  test "CU26 description is optional for any form of deposit and is kept" do
    w = setup()
    {:ok, %{document_id: id}} = deposit(w, "pedro", description: "Why it matters")
    assert {:ok, %{description: "Why it matters"}} = get(w, "pedro", id)

    {:ok, %{document_id: other}} = deposit(w, "pedro", title: "No note", text: "other")
    assert {:ok, got} = get(w, "pedro", other)
    refute Map.has_key?(got, :description)

    assert {:error, %{code: :invalid_input}} =
             deposit(w, "pedro",
               title: "Long",
               text: "long",
               description: String.duplicate("a", 2001)
             )
  end

  test "CU29 a link is never ingested, searched or turned into claims" do
    w = setup()
    {:ok, %{document_id: id}} = keep_link(w, "pedro", "https://example.com/a")

    assert {:error, %{code: :link_not_ingestable}} =
             Ingest.run(w.d, "pedro", %{request_id: req(), area: "projects", document_id: id})

    assert db(w).claims |> Tejente.Knowledge.Test.InMemory.OMap.values() == []
    assert db(w).fragments |> Tejente.Knowledge.Test.InMemory.OMap.values() == []
  end

  test "CU29 a link is not something to stream as a download" do
    w = setup()
    {:ok, %{document_id: id}} = keep_link(w, "pedro", "https://example.com/a")

    assert {:error, %{code: :link_not_downloadable}} =
             GetDocument.run(w.d, "pedro", %{document_id: id}, %{key: "web", content: :stream})
  end
end
