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
end
