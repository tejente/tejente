defmodule Tejente.Knowledge.Test.VaultFailureCases do
  @moduledoc """
  CU33 to CU35: what a use case answers and leaves when the vault fails, and when a retirement shreds a
  content between its store and its record. The module that uses it gives `world(opts)` (deps over one
  vault and its stores) and `down(store)` (a store while the vault is out of reach).
  """
  defmacro __using__(_) do
    # credo:disable-for-next-line Credo.Check.Refactor.LongQuoteBlocks
    quote do
      import Tejente.Knowledge.Test.Fixture, only: [req: 0, areas: 0]

      alias Tejente.Knowledge.Claims.Application.Propose

      alias Tejente.Knowledge.Documents.Application.{
        CompleteUpload,
        Deposit,
        GetDocument,
        RetireDocument
      }

      alias Tejente.Knowledge.Gaps.Application.ReportGap
      alias Tejente.Knowledge.Ingest.Application.Ingest
      alias Tejente.Knowledge.Test.ScriptedVault

      @content "# Report\n\nThe waterproofing of the roof was checked."
      @upload "u" <> String.duplicate("f", 30)

      defp sha(bytes), do: "sha256:" <> Base.encode16(:crypto.hash(:sha256, bytes), case: :lower)

      # projects keeps .txt files, so a file can be kept without being read
      defp keeping do
        rule = %{file_type: "txt", keep: "P1Y", visibility: "internal"}

        Enum.map(areas(), fn
          %{id: "projects"} = a -> %{a | policy: %{a.policy | retention: [rule]}}
          a -> a
        end)
      end

      defp start, do: world(areas: keeping())

      defp file(content),
        do: %{content: content, name: "report.txt", media_type: "text/plain"}

      defp keep_cmd(content \\ @content) do
        %{
          request_id: req(),
          area: "projects",
          extract: false,
          source: %{location: "drive://report.txt", file: file(content)}
        }
      end

      defp read_cmd(content \\ @content) do
        %{
          request_id: req(),
          area: "projects",
          source: %{location: "drive://report.txt", file: file(content)}
        }
      end

      defp propose_cmd(fields \\ %{}) do
        Map.merge(
          %{
            request_id: req(),
            type: :new,
            area: "projects",
            text: "The roof waterproofing was checked",
            source: %{location: "drive://report.txt", file: file(@content)}
          },
          fields
        )
      end

      defp deposit_cmd(fields \\ %{}),
        do:
          Map.merge(
            %{request_id: req(), area: "projects", title: "Report", text: @content},
            fields
          )

      defp deposit(d, fields \\ %{}), do: Deposit.run(d, "pedro", deposit_cmd(fields))

      # retires it at whatever store asks first, once
      defp retire_once(d, id),
        do: fn _ -> if Enum.any?(active(d), &(&1.id == id)), do: retire!(d, id) end

      # a document that holds the content, to retire between a store and a record
      defp kept!(d, content \\ @content) do
        {:ok, %{document_id: id}} = deposit(d, %{text: content, title: "Old"})
        id
      end

      defp retire!(d, id),
        do: {:ok, _} = RetireDocument.run(d, "pedro", %{request_id: req(), document_id: id})

      defp retiring(d, id), do: fn _ -> retire!(d, id) end

      defp stage!(d, content) do
        {:ok, handle} = d.vault.stage_open(d.scope, @upload, 1)
        {:ok, handle} = d.vault.stage_write(handle, content)
        {:ok, _} = d.vault.stage_close(handle)
      end

      defp complete_cmd(content \\ @content) do
        %{
          request_id: "upload:" <> req(),
          upload: @upload,
          area: "projects",
          title: "Report",
          name: "report.txt",
          media_type: "text/plain",
          size: byte_size(content),
          sha256: sha(content),
          part_size: byte_size(content)
        }
      end

      # everything a use case may leave behind
      defp written(d) do
        %{
          claims: d.claims.list(d.scope, %{}),
          documents: d.documents.list(d.scope, %{}),
          imports: d.imports.runnable(d.scope),
          gaps: d.gaps.list(d.scope, %{}),
          events: d.events.read(d.scope, %{}),
          notices: d.outbox.pending(d.scope, 100)
        }
      end

      defp saved(d, use_case, cmd),
        do: d.idempotency.get(d.scope, use_case <> ":" <> cmd.request_id)

      defp content_of(d, ref), do: (d.vault.get(d.scope, ref) || %{content: nil}).content

      defp readable?(d, id, content \\ @content) do
        case GetDocument.run(d, "pedro", %{document_id: id}) do
          {:ok, %{text: ^content}} -> true
          other -> other
        end
      end

      defp active(d),
        do: Enum.filter(d.documents.list(d.scope, %{}), &(&1.status == :active))

      defp unavailable(result) do
        assert {:error, %{code: :vault_unavailable, message: message}} = result
        assert message =~ "try again"
      end

      describe "the vault cannot store (CU33)" do
        test "CU33 ingest answers vault_unavailable and records nothing, kept or read" do
          for cmd <- [keep_cmd(), read_cmd()] do
            %{d: d} = start()
            down = ScriptedVault.script(d, fail: :all, down: &down/1)
            before = written(d)
            unavailable(Ingest.run(down, "pedro", cmd))
            assert written(d) == before
            assert saved(d, "ingest", cmd) == nil

            assert {:ok, %{status: status}} = Ingest.run(d, "pedro", cmd)
            assert status in [:custodied, :queued]
          end
        end

        test "CU33 ingest whose second store fails leaves only the deposit, and repeating ends with one" do
          %{d: d} = start()
          # the deposit is the first store, the one of `ingest` itself the second
          scripted = ScriptedVault.script(d, fail: [2])
          cmd = read_cmd()

          unavailable(Ingest.run(scripted, "pedro", cmd))
          assert ScriptedVault.puts() == 2
          assert [%{id: id}] = active(d)
          assert d.imports.runnable(d.scope) == []
          assert saved(d, "ingest", cmd) == nil

          assert {:ok, %{status: :queued}} = Ingest.run(d, "pedro", cmd)
          assert [%{vault_ref: ref, document_id: ^id}] = d.imports.runnable(d.scope)
          assert [%{id: ^id}] = active(d)
          assert content_of(d, ref) == @content
        end

        test "CU33 propose answers vault_unavailable and records nothing, and the gap stays open" do
          # published at once in an open area; queued, with a notice, in a reviewed one
          for {actor, area} <- [{"marta", "projects"}, {"pedro", "building-solutions"}] do
            %{d: d} = start()

            {:ok, %{gap_id: gap}} =
              ReportGap.run(d, "pedro", %{request_id: req(), question: "Roof?"})

            down = ScriptedVault.script(d, fail: :all, down: &down/1)
            cmd = propose_cmd(%{area: area, resolves_gap: gap})
            before = written(d)
            unavailable(Propose.run(down, actor, cmd))
            assert written(d) == before
            assert saved(d, "propose", cmd) == nil
            assert {:ok, %{claim_id: id}} = Propose.run(d, actor, cmd)
            assert content_of(d, d.claims.get(d.scope, id).source.vault_ref) == @content
          end
        end

        test "CU33 a deposit and a completion answer vault_unavailable and record nothing" do
          %{d: d} = start()
          stage!(d, @content)
          down = ScriptedVault.script(d, fail: :all, down: &down/1)
          before = written(d)

          unavailable(deposit(down))
          unavailable(CompleteUpload.run(down, "pedro", complete_cmd()))
          assert written(d) == before
          assert d.vault.stage_parts(d.scope, @upload) == %{1 => byte_size(@content)}
        end
      end

      describe "a retirement between the store and the record (CU34)" do
        test "CU34 ingest keeps a content that can be read" do
          %{d: d} = start()
          old = kept!(d)
          scripted = ScriptedVault.script(d, after_put: %{1 => retiring(d, old)})
          cmd = keep_cmd()

          assert {:ok, %{status: :custodied, vault_ref: ref}} = Ingest.run(scripted, "pedro", cmd)
          assert content_of(d, ref) == @content
          assert ScriptedVault.puts() == 2
        end

        test "CU34 ingest that reads the file keeps it through a retirement at either store" do
          for n <- [1, 2] do
            %{d: d} = start()
            old = kept!(d)
            scripted = ScriptedVault.script(d, after_put: %{n => retire_once(d, old)})

            assert {:ok, %{status: :queued}} = Ingest.run(scripted, "pedro", read_cmd())
            assert [%{vault_ref: ref}] = d.imports.runnable(d.scope)
            assert content_of(d, ref) == @content
          end
        end

        test "CU34 propose keeps a content that can be read" do
          %{d: d} = start()
          old = kept!(d)
          scripted = ScriptedVault.script(d, after_put: %{1 => retiring(d, old)})

          assert {:ok, %{claim_id: id}} = Propose.run(scripted, "marta", propose_cmd())
          assert content_of(d, d.claims.get(d.scope, id).source.vault_ref) == @content
          assert [_] = d.claims.list(d.scope, %{})
        end

        test "CU34 a deposit keeps a content that can be read" do
          %{d: d} = start()
          old = kept!(d)
          scripted = ScriptedVault.script(d, after_put: %{1 => retiring(d, old)})

          assert {:ok, %{document_id: id, version: 1}} = deposit(scripted)
          assert id != old
          assert readable?(d, id) == true
        end

        test "CU34 a completion keeps a content that can be read" do
          %{d: d} = start()
          old = kept!(d)
          stage!(d, @content)
          scripted = ScriptedVault.script(d, after_put: %{1 => retiring(d, old)})

          assert {:ok, %{document_id: id}} =
                   CompleteUpload.run(scripted, "pedro", complete_cmd())

          assert readable?(d, id) == true
          assert d.vault.stage_parts(d.scope, @upload) == %{}
        end

        test "CU34 a deposit whose second store fails records nothing, and repeating keeps one version" do
          %{d: d} = start()
          old = kept!(d)

          scripted =
            ScriptedVault.script(d, fail: [2], down: &down/1, after_put: %{1 => retiring(d, old)})

          cmd = deposit_cmd()
          unavailable(Deposit.run(scripted, "pedro", cmd))
          assert active(d) == []
          assert saved(d, "custody_deposit", cmd) == nil

          assert {:ok, %{document_id: id, version: 1} = result} = Deposit.run(d, "pedro", cmd)
          assert Deposit.run(d, "pedro", cmd) == {:ok, result}
          assert [%{id: ^id, versions: [_]}] = active(d)
          assert readable?(d, id) == true
        end

        test "CU34 a completion whose second store fails keeps the parts, and repeating keeps one version" do
          %{d: d} = start()
          old = kept!(d)
          stage!(d, @content)

          scripted =
            ScriptedVault.script(d, fail: [2], down: &down/1, after_put: %{1 => retiring(d, old)})

          cmd = complete_cmd()
          unavailable(CompleteUpload.run(scripted, "pedro", cmd))
          assert active(d) == []
          assert saved(d, "custody_deposit", cmd) == nil
          assert d.vault.stage_parts(d.scope, @upload) == %{1 => byte_size(@content)}

          assert {:ok, %{document_id: id, version: 1} = result} =
                   CompleteUpload.run(d, "pedro", cmd)

          assert CompleteUpload.run(d, "pedro", cmd) == {:ok, result}
          assert [%{id: ^id, versions: [_]}] = active(d)
          assert readable?(d, id) == true
        end

        test "CU34 ingest and propose whose second store fails record nothing, and repeating works" do
          for {use_case, run, cmd} <- [
                {"ingest", &Ingest.run/3, keep_cmd()},
                {"propose", &Propose.run/3, propose_cmd()}
              ] do
            %{d: d} = start()
            old = kept!(d)

            scripted =
              ScriptedVault.script(d,
                fail: [2],
                down: &down/1,
                after_put: %{1 => retiring(d, old)}
              )

            unavailable(run.(scripted, "pedro", cmd))
            assert saved(d, use_case, cmd) == nil
            assert d.claims.list(d.scope, %{}) == []

            assert {:ok, result} = run.(d, "pedro", cmd)
            ref = result[:vault_ref] || d.claims.get(d.scope, result.claim_id).source.vault_ref
            assert content_of(d, ref) == @content
            assert run.(d, "pedro", cmd) == {:ok, result}
          end
        end

        test "CU34 a repetition with other bytes after a failure records those, and nothing of the first" do
          %{d: d} = start()
          cmd = deposit_cmd()
          down = ScriptedVault.script(d, fail: :all, down: &down/1)
          unavailable(Deposit.run(down, "pedro", cmd))

          assert {:ok, %{document_id: id, sha256: hash}} =
                   Deposit.run(d, "pedro", %{cmd | text: "Other bytes"})

          assert hash == sha("Other bytes")
          assert [%{id: ^id, versions: [_]}] = active(d)
        end

        test "CU34 a content that is gone at every record is never answered as kept" do
          %{d: d} = start()
          shred = fn {:ok, %{ref: ref}} -> :ok = d.vault.shred(d.scope, ref) end
          scripted = ScriptedVault.script(d, after_put: %{every: shred})
          before = written(d)

          unavailable(deposit(scripted))
          unavailable(Propose.run(scripted, "marta", propose_cmd()))
          unavailable(Ingest.run(scripted, "pedro", keep_cmd()))
          assert written(d) == before
        end
      end

      describe "a content that cannot be read now (CU35)" do
        defp downloads(d, id), do: d.documents.get(d.scope, id).downloads

        defp not_read(d, broken, id) do
          before = {downloads(d, id), d.events.read(d.scope, %{})}

          assert {:error, %{code: :content_unavailable, message: message}} =
                   GetDocument.run(broken, "pedro", %{document_id: id})

          assert message =~ "try again"
          assert {downloads(d, id), d.events.read(d.scope, %{})} == before
        end

        test "CU35 a small text and a link that fail while they are read count no download" do
          %{d: d} = start()
          {:ok, %{document_id: text}} = deposit(d)
          {:ok, %{document_id: link}} = deposit(d, %{text: nil, url: "https://example.org/roof"})

          failing = fn _ ->
            Stream.map([:file], fn _ ->
              raise Tejente.Knowledge.Shared.Domain.VaultReadError,
                label: "x",
                reason: :cannot_open
            end)
          end

          broken = ScriptedVault.script(d, read: failing)
          not_read(d, broken, text)
          not_read(d, broken, link)
        end

        test "CU35 a failure after the first chunk counts no download, and another error is not hidden" do
          %{d: d} = start()
          {:ok, %{document_id: id}} = deposit(d)

          late = fn _ ->
            Stream.map([1, 2], fn
              1 ->
                "# Rep"

              2 ->
                raise Tejente.Knowledge.Shared.Domain.VaultReadError,
                  label: "x",
                  reason: :cannot_open
            end)
          end

          not_read(d, ScriptedVault.script(d, read: late), id)

          bug = fn _ -> Stream.map([1], fn _ -> raise "a bug" end) end

          assert_raise RuntimeError, "a bug", fn ->
            GetDocument.run(ScriptedVault.script(d, read: bug), "pedro", %{document_id: id})
          end
        end

        test "CU35 a shredded content counts no download" do
          %{d: d} = start()
          {:ok, %{document_id: id, sha256: _}} = deposit(d)
          [%{versions: [%{vault_ref: ref}]}] = d.documents.list(d.scope, %{})
          :ok = d.vault.shred(d.scope, ref)

          assert {:error, %{code: :content_unavailable}} =
                   GetDocument.run(d, "pedro", %{document_id: id})

          assert downloads(d, id) == []
        end
      end
    end
  end
end
