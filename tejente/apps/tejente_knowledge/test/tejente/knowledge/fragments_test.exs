defmodule Tejente.Knowledge.FragmentsTest do
  @moduledoc "EV1–EV4 (request 13): the original goes to custody first and its text stays as evidence."
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Disputes.Application.Dispute
  alias Tejente.Knowledge.Documents.Application.{Deposit, RetireDocument}
  alias Tejente.Knowledge.Ingest.Application.{Ingest, RunImports}
  alias Tejente.Knowledge.Search.Application.{GetClaim, Search}
  alias Tejente.Knowledge.Test.InMemory.{OMap, ScriptedLlm}

  @facades "Ventilated facade insulation uses 8 cm mineral wool in zone B. The client asked for a darker colour."
  @roofs "Flat roof waterproofing uses EPDM membranes on every project."
  @text "# Facades\n#{@facades}\n\n# Roofs\n#{@roofs}"

  defp file(text, name \\ "quality-report.txt"),
    do: %{content: text, name: name, media_type: "text/plain"}

  # The model extracts nothing: these tests are about the evidence, not about the claims.
  defp world(config \\ %{}) do
    w = Tejente.Knowledge.Test.Fixture.setup(areas: keep_areas(), config: config)

    ScriptedLlm.respond(w.env, fn _req ->
      %{"claims" => [], "results" => [], "questions" => []}
    end)

    w
  end

  # projects keeps .txt files for one year (custody rule of the area).
  defp keep_areas do
    Enum.map(areas(), fn
      %{id: "projects"} = a ->
        keep = [%{file_type: "txt", keep: "P1Y", visibility: "internal"}]
        %{a | policy: %{a.policy | retention: keep}}

      a ->
        a
    end)
  end

  defp ingest(w, cmd) do
    {:ok, r} = Ingest.run(w.d, "marta", Map.put(cmd, :request_id, req()))
    r
  end

  defp ingest_file(w, text) do
    ingest(w, %{area: "projects", source: %{location: "drive://q.txt", file: file(text)}})
  end

  defp run_imports(w), do: elem(RunImports.run(w.d), 1)
  defp job(w, id), do: OMap.get(db(w).imports, id)
  defp documents(w), do: OMap.values(db(w).documents)

  defp fragments(w, document_id, version),
    do: w.d.fragments.list_version(w.d.scope, document_id, version)

  defp fragment_vectors(w),
    do: db(w).vectors |> OMap.values() |> Enum.filter(&(&1.meta[:kind] == :fragment))

  describe "ingest keeps the original first" do
    test "EV1 a file sent to ingest is deposited in custody and the job works on that document" do
      w = world()
      assert %{status: :queued, job_id: id} = ingest_file(w, @text)

      assert [document] = documents(w)
      assert %{document_id: document_id, document_version: 1} = job(w, id)
      assert document_id == document.id
      assert document.area == "projects"
      assert [%{number: 1, name: "quality-report.txt"}] = document.versions
    end

    test "EV1 sending the same file twice is the same document" do
      w = world()
      ingest_file(w, @text)
      ingest_file(w, @text)
      assert [_one] = documents(w)
    end

    test "EV1 keeping a file without extracting it makes no fragments" do
      w = world()

      assert %{status: :custodied} =
               ingest(w, %{
                 area: "projects",
                 extract: false,
                 source: %{location: "drive://q.txt", file: file(@text)}
               })

      assert fragment_vectors(w) == []
    end
  end

  describe "fragments" do
    test "EV2 each segment of an ingested document becomes a fragment with its provenance" do
      w = world()
      %{job_id: id} = ingest_file(w, @text)
      run_imports(w)

      %{document_id: document_id} = job(w, id)
      [document] = documents(w)
      [version] = document.versions

      assert [first, second] = fragments(w, document_id, 1)
      assert [first.position, second.position] == [0, 1]
      assert first.text =~ "8 cm mineral wool"
      assert second.text =~ "EPDM"
      assert first.area == "projects"
      assert first.version_sha256 == version.sha256
      assert first.text_hash != second.text_hash
      assert length(fragment_vectors(w)) == 2
    end

    test "EV2 a document that is only shared never makes fragments or embeddings" do
      w = world()

      {:ok, _} =
        Deposit.run(w.d, "marta", %{
          request_id: req(),
          area: "projects",
          title: "Report",
          file: file(@text)
        })

      run_imports(w)
      assert fragment_vectors(w) == []
    end

    test "EV3 a new version embeds only the text that changed" do
      w = world()
      %{job_id: id} = ingest_file(w, @text)
      run_imports(w)
      %{document_id: document_id} = job(w, id)
      assert length(fragment_vectors(w)) == 2

      {:ok, %{version: 2}} =
        Deposit.run(w.d, "marta", %{
          request_id: req(),
          document_id: document_id,
          file: file("# Facades\n#{@facades}\n\n# Roofs\nFlat roofs use PVC sheets now.")
        })

      %{status: :queued} =
        ingest(w, %{
          area: "projects",
          document_id: document_id,
          version: 2,
          source: %{location: "drive://q.txt"}
        })

      run_imports(w)

      assert [%{position: 0}, %{position: 1}] = fragments(w, document_id, 2)
      # the facades paragraph kept its vector; only the roofs paragraph was embedded
      assert length(fragment_vectors(w)) == 3
    end

    test "EV2 a network that keeps no evidence ingests as before" do
      w = world(%{evidence_index: false})
      %{job_id: id} = ingest_file(w, @text)
      run_imports(w)
      %{document_id: document_id} = job(w, id)
      assert fragments(w, document_id, 1) == []
      assert fragment_vectors(w) == []
    end
  end

  describe "limits" do
    test "EV4 a file over the area's limit is refused before anything is processed, saying the limit" do
      areas =
        Enum.map(areas(), fn
          %{id: "projects"} = a -> %{a | policy: %{a.policy | custody: %{max_bytes: 10}}}
          a -> a
        end)

      w = Tejente.Knowledge.Test.Fixture.setup(areas: areas)

      assert {:error, %{code: :file_too_large, message: message}} =
               Ingest.run(w.d, "marta", %{
                 request_id: req(),
                 area: "projects",
                 source: %{location: "drive://q.txt", file: file(@text)}
               })

      assert message =~ "at most 10 bytes"
      assert OMap.values(db(w).imports) == []
    end
  end

  describe "claims point to their evidence" do
    @claim "Ventilated facade insulation uses 8 cm mineral wool in zone B."

    # The model extracts one claim from the facades section and nothing else; the detail about the
    # client's colour is what the summary leaves out.
    defp extracting(w) do
      ScriptedLlm.respond(w.env, fn req ->
        cond do
          String.starts_with?(req.system, "You write the questions") ->
            %{"questions" => []}

          String.contains?(req.prompt, "# Facades") ->
            %{"claims" => [%{"text" => @claim, "excerpt" => @claim}]}

          true ->
            %{"claims" => []}
        end
      end)
    end

    defp imported_claim(w, job_id) do
      db(w).claims
      |> OMap.values()
      |> Enum.find(&(&1.import && &1.import.job == job_id))
    end

    test "EV5 a claim extracted from a segment links to the fragment it came from" do
      w = world()
      extracting(w)
      %{job_id: id} = ingest_file(w, @text)
      run_imports(w)
      claim = imported_claim(w, id)

      assert [fragment] = w.d.fragments.linked(w.d.scope, claim.id)
      assert fragment.position == 0
      assert fragment.text =~ "darker colour"
    end

    test "EV7 get_claim gives the evidence only when asked, labelled and with its provenance" do
      w = world()
      extracting(w)
      %{job_id: id} = ingest_file(w, @text)
      run_imports(w)
      claim = imported_claim(w, id)
      %{document_id: document_id} = job(w, id)
      [document] = documents(w)
      [version] = document.versions

      {:ok, plain} = GetClaim.run(w.d, "marta", %{id: claim.id})
      refute Map.has_key?(plain, :evidence)

      {:ok, %{evidence: [evidence]}} =
        GetClaim.run(w.d, "marta", %{id: claim.id, include_evidence: true})

      assert evidence.kind == "evidence"
      assert evidence.status == "unapproved"
      assert evidence.text =~ "The client asked for a darker colour"
      assert evidence.notice =~ "not an approved claim"

      assert evidence.document == %{
               id: document_id,
               title: "quality-report.txt",
               version: 1,
               sha256: version.sha256,
               position: 0,
               area: "projects"
             }
    end

    test "EV7 a claim with no document behind it has no evidence" do
      w = world()
      claim_id = active_claim(w, area: "projects", text: "Zone B limit is 0.41.")

      assert {:ok, %{evidence: []}} =
               GetClaim.run(w.d, "marta", %{id: claim_id, include_evidence: true})
    end
  end

  describe "search, two floors" do
    defp search(w, actor, question) do
      {:ok, r} = Search.run(w.d, actor, %{question: question})
      r
    end

    defp predicted_gaps(w),
      do: db(w).gaps |> OMap.values() |> Enum.filter(&(&1.kind == :predicted))

    # A document with a paragraph on facades (a claim is extracted from it, still in review) and
    # one on roofs that no claim covers.
    defp ingested(w) do
      extracting(w)
      %{job_id: id} = ingest_file(w, @text)
      run_imports(w)
      id
    end

    test "EV6 text no claim covers comes back as evidence, labelled, never as a result" do
      w = world()
      ingested(w)

      r = search(w, "marta", @roofs)

      assert r.results == []
      assert r.outcome in [:none, :weak]
      assert [evidence | _] = r.evidence
      assert %{kind: "evidence", status: "unapproved"} = evidence
      assert evidence.text =~ "EPDM"

      assert %{title: "quality-report.txt", version: 1, position: 1, area: "projects"} =
               evidence.document

      assert r.guidance =~ "never as what the company affirms"
    end

    test "EV6 the question becomes a predicted gap in the area of the document, once" do
      w = world()
      ingested(w)
      assert predicted_gaps(w) == []

      search(w, "marta", @roofs)
      assert [gap] = predicted_gaps(w)
      assert gap.question == @roofs
      assert gap.area == "projects"
      # GP6: it says where the answer is, so its owner only has to approve a claim
      assert gap.origin == :evidence

      assert %{title: "quality-report.txt", version: 1, position: 1, excerpt: excerpt} =
               gap.possible_evidence

      assert excerpt =~ "EPDM"
      assert gap.requesters == ["marta"]

      search(w, "pedro", @roofs)
      assert [%{requesters: ["marta", "pedro"], count: 2}] = predicted_gaps(w)
    end

    test "EV6 when a claim answers, there is no evidence floor and no gap" do
      w = world()
      id = ingested(w)
      claim = Enum.find(OMap.values(db(w).claims), &(&1.import && &1.import.job == id))

      {:ok, _} =
        Decide.run(w.d, "marta", %{request_id: req(), ids: [claim.id], action: :approve})

      r = search(w, "marta", @claim)
      assert r.outcome == :answered
      assert [%{id: claim_id}] = Enum.take(r.results, 1)
      assert claim_id == claim.id
      refute Map.has_key?(r, :evidence)
      assert predicted_gaps(w) == []
    end

    test "EV6 a lookup that is not a question (record: false) predicts no gap" do
      w = world()
      ingested(w)
      {:ok, r} = Search.run(w.d, "marta", %{question: @roofs}, %{record: false})
      assert [_ | _] = r.evidence
      assert predicted_gaps(w) == []
    end

    test "EV9 whoever cannot see the area finds neither its evidence nor a gap about it" do
      areas =
        Enum.map(keep_areas(), fn
          %{id: "projects"} = a -> %{a | policy: %{a.policy | default_visibility: "role:partner"}}
          a -> a
        end)

      w = Tejente.Knowledge.Test.Fixture.setup(areas: areas)
      extracting(w)
      ingest_file(w, @text)
      run_imports(w)

      assert [_ | _] = search(w, "marta", @roofs).evidence

      r = search(w, "pedro", @roofs)
      refute Map.has_key?(r, :evidence)
    end

    test "EV6 a network that keeps no evidence answers as before" do
      w = world(%{evidence_index: false})
      ingested(w)
      refute Map.has_key?(search(w, "marta", @roofs), :evidence)
    end
  end

  describe "evidence follows what it evidences" do
    test "EV8 retiring the document takes its fragments and vectors out of the search" do
      w = world()
      id = ingested(w)
      claim = Enum.find(OMap.values(db(w).claims), &(&1.import && &1.import.job == id))
      %{document_id: document_id} = job(w, id)
      assert [_ | _] = search(w, "marta", @roofs).evidence

      {:ok, %{status: :retired}} =
        RetireDocument.run(w.d, "marta", %{request_id: req(), document_id: document_id})

      r = search(w, "marta", @roofs)
      refute Map.has_key?(r, :evidence)
      assert w.d.fragments.list_document(w.d.scope, document_id) == []
      assert fragment_vectors(w) == []
      assert w.d.fragments.linked(w.d.scope, claim.id) == []
      # the claim taken from the document is not touched
      assert OMap.get(db(w).claims, claim.id).state == :proposed
    end

    test "EV8 a claim that is rejected stops its fragment answering; the rest of the document stays" do
      w = world()
      id = ingested(w)
      claim = Enum.find(OMap.values(db(w).claims), &(&1.import && &1.import.job == id))
      assert [facades | _] = search(w, "marta", @facades).evidence
      assert facades.text =~ "darker colour"

      {:ok, _} =
        Decide.run(w.d, "marta", %{
          request_id: req(),
          ids: [claim.id],
          action: :reject,
          reason: "No"
        })

      refute Map.has_key?(search(w, "marta", @facades), :evidence)
      # the roofs paragraph, which no claim was taken from, is still text of the document
      assert [%{text: roofs}] = search(w, "marta", @roofs).evidence
      assert roofs =~ "EPDM"
    end

    test "EV8 a claim that is disputed stops its fragment answering" do
      w = world()
      id = ingested(w)
      claim = Enum.find(OMap.values(db(w).claims), &(&1.import && &1.import.job == id))
      {:ok, _} = Decide.run(w.d, "marta", %{request_id: req(), ids: [claim.id], action: :approve})
      assert search(w, "marta", @facades).outcome == :answered

      {:ok, _} =
        Dispute.run(w.d, "pedro", %{
          id: claim.id,
          type: :doubtful,
          reason: "6 cm on site.",
          request_id: req()
        })

      assert OMap.get(db(w).claims, claim.id).state == :disputed
      r = search(w, "marta", @facades)
      # nothing active answers now, so the evidence floor is open, and still the doubted claim's
      # text is not offered
      assert r.outcome in [:none, :weak]
      refute Enum.any?(Map.get(r, :evidence, []), &(&1.text =~ "darker colour"))
    end
  end
end
