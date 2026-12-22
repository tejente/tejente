defmodule Tejente.Knowledge.IngestPagesTest do
  @moduledoc "EV10–EV13 (SPRINT-084): a document whose reader gives pages is cited by page."
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.Ingest.Application.{Ingest, RunImports}
  alias Tejente.Knowledge.Search.Application.{GetClaim, Search}
  alias Tejente.Knowledge.Shared.Domain.TargetKind
  alias Tejente.Knowledge.Test.InMemory.{OMap, PagedReader, PlainTextReader, ScriptedLlm}

  defmodule FailsSecondLink do
    @moduledoc "The fragment store, failing the second link this process asks for."
    alias Tejente.Knowledge.Test.InMemory.FragmentStore

    defdelegate excerpts(reader, claim_id), to: FragmentStore

    defdelegate list_document(reader, id), to: FragmentStore
    defdelegate list_version(reader, id, version), to: FragmentStore
    defdelegate save_all(tx, fragments), to: FragmentStore
    defdelegate get_many(reader, ids), to: FragmentStore

    def link(tx, claim_id, fragment_id, excerpt) do
      n = Process.get(__MODULE__, 0) + 1
      Process.put(__MODULE__, n)
      if n == 2, do: raise("store down")
      FragmentStore.link(tx, claim_id, fragment_id, excerpt)
    end
  end

  @before "Text just before, as context only"
  @after_text "The text that follows is context only"

  defp world(config, reader \\ PagedReader) do
    w =
      Tejente.Knowledge.Test.Fixture.setup(config: Map.merge(%{suggest_links: :off}, config))

    %{w | d: %{w.d | reader: reader}}
  end

  # The model answers the n-th extraction call (from 0) with the excerpts listed for it.
  defp extracting(w, by_call) do
    ScriptedLlm.respond(w.env, fn req ->
      if String.starts_with?(req.system, "You extract atomic") do
        n = length(extractions(w)) - 1

        %{
          "claims" =>
            for(e <- Map.get(by_call, n, []), do: %{"text" => "Claim: #{e}", "excerpt" => e})
        }
      else
        %{"questions" => []}
      end
    end)
  end

  defp extractions(w),
    do:
      Enum.filter(ScriptedLlm.calls(w.env), &String.starts_with?(&1.system, "You extract atomic"))

  defp prompts(w), do: Enum.map(extractions(w), & &1.prompt)

  defp ingest(w, content) do
    {:ok, %{job_id: id}} =
      Ingest.run(w.d, "marta", %{
        request_id: req(),
        area: "projects",
        source: %{
          location: "drive://manual.txt",
          file: %{content: content, name: "manual.txt", media_type: "text/plain"}
        }
      })

    id
  end

  defp import!(w, content) do
    id = ingest(w, content)
    {:ok, _} = RunImports.run(w.d)
    OMap.get(db(w).imports, id)
  end

  defp fragments(w, job), do: w.d.fragments.list_version(w.d.scope, job.document_id, 1)

  defp claims(w),
    do: db(w).claims |> OMap.values() |> Enum.sort_by(& &1.source.excerpt)

  defp claim_of(w, excerpt), do: Enum.find(claims(w), &(&1.source.excerpt == excerpt))

  defp pages_of(w, excerpt),
    do: w.d.fragments.linked(w.d.scope, claim_of(w, excerpt).id) |> Enum.map(& &1.page)

  @three "Alpha rule applies to roofs.\fBeta rule applies to walls.\fGamma rule applies to floors."

  describe "pages" do
    test "EV10 three short pages read in one call give three fragments with pages 1, 2 and 3" do
      w = world(%{})
      extracting(w, %{})
      job = import!(w, @three)

      assert job.status == :done
      assert [_one] = extractions(w)
      assert [%{page: 1}, %{page: 2}, %{page: 3}] = fragments(w, job)
      assert Enum.map(fragments(w, job), & &1.position) == [0, 1, 2]
      assert Enum.map(fragments(w, job), & &1.text) == String.split(@three, "\f")
    end

    test "EV10 a long page gives several fragments of that page, cut at words, and none spans two" do
      w = world(%{segment_chars: 40})
      extracting(w, %{})
      long = Enum.map_join(1..20, " ", &"word#{&1}")
      job = import!(w, long <> "\fShort second page.")

      found = fragments(w, job)
      assert Enum.all?(found, &(String.length(&1.text) <= 40))
      {first, second} = Enum.split_with(found, &(&1.page == 1))
      assert length(first) > 1
      assert Enum.map_join(first, " ", & &1.text) == long
      assert Enum.map(second, & &1.text) == ["Short second page."]
    end

    test "EV10 a page number is its position in the file, and a new title starts a new call" do
      w = world(%{})
      extracting(w, %{})
      job = import!(w, "\f# Roofs\nTitled page two.\fPage three.\f# Walls\nPage four.")

      assert Enum.map(fragments(w, job), & &1.page) == [2, 3, 4]

      assert Enum.map(job.segments, &{&1[:title], Enum.map(&1.parts, fn p -> p.page end)}) ==
               [{"Roofs", [2, 3]}, {"Walls", [4]}]

      # a segment keeps the text of its parts, so code that knows no parts still reads the job
      for s <- job.segments, do: assert(s.text == Enum.map_join(s.parts, "\n\n", & &1.text))
    end

    test "EV10 text and Markdown keep segments without parts and fragments without page" do
      w = world(%{}, PlainTextReader)
      extracting(w, %{})
      job = import!(w, "# A\nOne.\n# B\nTwo.")

      assert job.segments == [%{title: "A", text: "One."}, %{title: "B", text: "Two."}]
      assert Enum.map(fragments(w, job), & &1.page) == [nil, nil]
    end
  end

  # Two pages that do not fit in one call of 60 characters.
  @p1 "The first page says that roofs use membranes of EPDM always."
  @p2 "The second page says that walls use mineral wool in zone B."
  @p3 "The third page says that floors use cork under the screed."

  describe "context of the neighbours" do
    test "EV11 the call carries the end of the previous segment and the start of the next, marked" do
      w = world(%{segment_chars: 70})
      extracting(w, %{})
      import!(w, "# Manual\n#{@p1}\f#{@p2}\f#{@p3}")

      assert [first, second, third] = prompts(w)
      refute first =~ @before
      assert first =~ @after_text
      assert first =~ @p2
      assert second =~ @before
      assert second =~ "Last heading before this text (context only): Manual"
      assert second =~ @p1
      assert second =~ @p3
      assert third =~ @before
      refute third =~ @after_text
    end

    test "EV11 the context is about 500 characters on each side, cut at a word" do
      w = world(%{segment_chars: 1200})
      extracting(w, %{})
      page = fn tag -> Enum.map_join(1..150, " ", &"#{tag}#{&1}") end
      import!(w, page.("aa") <> "\f" <> page.("bb") <> "\f" <> page.("cc"))

      assert [_, second, _] = prompts(w)
      [_, rest] = String.split(second, "take no statement and no excerpt from it.\n")
      [before, rest] = String.split(rest, "\nEnd of that context.")
      [_, later] = String.split(rest, "no statement starts there.\n")

      for text <- [before, later] do
        assert String.length(text) in 450..500
        assert Enum.all?(String.split(text), &Regex.match?(~r/^(aa|bb|cc)\d+$/, &1))
      end

      assert String.ends_with?(before, "aa150")
      assert String.starts_with?(later, "cc1 ")
    end

    test "EV11 text and Markdown carry no context" do
      w = world(%{segment_chars: 70}, PlainTextReader)
      extracting(w, %{})
      import!(w, "#{@p1}\n\n#{@p2}\n\n#{@p3}")

      assert length(prompts(w)) == 3
      for p <- prompts(w), do: refute(p =~ "context only")
    end
  end

  describe "the excerpt and its pages" do
    test "EV12 a claim whose excerpt is on page 2 links only to the fragment of page 2" do
      w = world(%{})
      excerpt = "Beta rule applies to walls."
      extracting(w, %{0 => [excerpt]})
      job = import!(w, @three)

      assert pages_of(w, excerpt) == [2]
      id = claim_of(w, excerpt).id

      assert w.d.fragments.excerpts(w.d.scope, id) ==
               %{"#{job.document_id}:v1:1" => excerpt}
    end

    @four_five "p1.\fp2.\fp3.\fThe deadline is thirty\fdays after delivery.\fp6."

    test "EV12 an excerpt from the end of page 4 to the start of page 5 links to both, in one segment" do
      w = world(%{})
      excerpt = "deadline is thirty days after delivery"
      extracting(w, %{0 => [excerpt]})
      job = import!(w, @four_five)

      assert [_one] = job.segments
      assert pages_of(w, excerpt) == [4, 5]
    end

    test "EV12 an excerpt from the end of page 4 to the start of page 5 links to both, in two segments" do
      w = world(%{segment_chars: 40})
      excerpt = "deadline is thirty days after delivery"
      extracting(w, %{0 => [excerpt]})
      job = import!(w, "p1.\fThe deadline is thirty\fdays after delivery and no later.\f")

      assert [%{parts: [%{page: 1}, %{page: 2}]}, %{parts: [%{page: 3}]}] = job.segments
      assert pages_of(w, excerpt) == [2, 3]
    end

    test "EV12 an excerpt that covers three pages links to the three" do
      w = world(%{})
      excerpt = "rule applies to roofs. Beta rule applies to walls. Gamma"
      extracting(w, %{0 => [excerpt]})
      import!(w, @three)

      assert pages_of(w, excerpt) == [1, 2, 3]
    end

    test "EV12 an excerpt repeated in the segment links to its first place" do
      w = world(%{})
      excerpt = "Same sentence."
      extracting(w, %{0 => [excerpt]})
      import!(w, "Intro.\fSame sentence.\fSame sentence.")

      assert pages_of(w, excerpt) == [2]
    end

    test "EV12 case, line breaks and non-ASCII text are compared as before; hyphens stay" do
      w = world(%{})
      found = "SEÑAL   €5 del cañón\nÑandú 日本語"
      hyphen = "ventilated facade"
      extracting(w, %{0 => [found, hyphen]})

      job =
        import!(
          w,
          "Ñññ ééé «» 日本語テキスト.\fLa señal\n€5 del cañón ñandú\f日本語 ends.\fventi-\nlated facade"
        )

      assert pages_of(w, found) == [2, 3]
      assert claim_of(w, hyphen) == nil
      assert job.counts.dropped == 1
    end

    test "EV12 an excerpt only in the previous context is dropped and counted, as one found nowhere" do
      w = world(%{segment_chars: 70})
      extracting(w, %{1 => [@p1, "membranes of EPDM always. The second page", "nowhere at all"]})
      job = import!(w, "#{@p1}\f#{@p2}")

      assert claims(w) == []
      assert job.counts.dropped == 3
    end

    test "EV12 an excerpt that starts in the next segment belongs to that segment" do
      w = world(%{segment_chars: 70})
      extracting(w, %{0 => [@p2], 1 => [@p2]})
      job = import!(w, "#{@p1}\f#{@p2}")

      assert [%{source: %{excerpt: @p2}}] = claims(w)
      assert job.counts.dropped == 1
      assert pages_of(w, @p2) == [2]
    end

    test "EV12 a segment run again links each claim where its own excerpt is" do
      w = world(%{max_import_attempts: 3})
      first = "Alpha rule applies to roofs."
      other = "Gamma rule applies to floors."
      again = :counters.new(1, [])

      ScriptedLlm.respond(w.env, fn req ->
        if String.starts_with?(req.system, "You extract atomic") do
          :counters.add(again, 1, 1)

          excerpts =
            if :counters.get(again, 1) == 1,
              do: [first, "Beta rule applies to walls."],
              else: [other, "Beta rule applies to walls."]

          %{"claims" => Enum.map(excerpts, &%{"text" => "Claim: #{&1}", "excerpt" => &1})}
        else
          %{"questions" => []}
        end
      end)

      ingest(w, @three)
      # the second link of the segment fails once, after both proposals are saved
      {:ok, %{pending: [_]}} = RunImports.run(%{w.d | fragments: FailsSecondLink})
      {:ok, %{finished: [_]}} = RunImports.run(w.d)

      assert pages_of(w, first) == [1]
      assert claim_of(w, other) == nil
    end
  end

  describe "claims sent already extracted" do
    # The document is ingested first, so it has fragments; then claims about it come already extracted.
    defp pre_extracted!(w, job, excerpt) do
      {:ok, %{job_id: id}} =
        Ingest.run(w.d, "marta", %{
          request_id: req(),
          area: "projects",
          mode: :pre_extracted,
          document_id: job.document_id,
          claims: [
            %{
              text: "Claim: #{excerpt}",
              excerpt: excerpt,
              excerpt_fingerprint: TargetKind.fingerprint(excerpt)
            }
          ]
        })

      {:ok, %{finished: [^id]}} = RunImports.run(w.d)

      {:ok, %{evidence: evidence}} =
        GetClaim.run(w.d, "marta", %{id: claim_of(w, excerpt).id, include_evidence: true})

      evidence
    end

    test "EV5 a pre_extracted claim on a document with pages cites no page it was not taken from" do
      w = world(%{})
      extracting(w, %{})
      job = import!(w, "cover page\ftoc page\fthe deadline is thirty days")

      assert pre_extracted!(w, job, "the deadline is thirty days") == []
    end

    test "EV5 a pre_extracted claim on Markdown keeps the link it had" do
      w = world(%{}, PlainTextReader)
      extracting(w, %{})
      job = import!(w, "# Cover\ncover text\n# Terms\nthe deadline is thirty days")

      assert [%{document: document, text: "cover text"}] =
               pre_extracted!(w, job, "the deadline is thirty days")

      assert document.position == 0
      refute Map.has_key?(document, :page)
    end
  end

  describe "a job in flight" do
    test "EV10 a job saved without parts, half done, resumes and finishes with the same links" do
      text = "#{@p1}\n\n#{@p2}\n\n#{@p3}"
      w = world(%{segment_chars: 70, max_import_attempts: 3}, PlainTextReader)

      down = :atomics.new(1, [])

      ScriptedLlm.respond(w.env, fn req ->
        if String.starts_with?(req.system, "You extract atomic") do
          if req.prompt =~ @p2 and :atomics.get(down, 1) == 0, do: raise("model down")

          excerpt = Enum.find([@p1, @p2, @p3], &(req.prompt =~ &1))
          %{"claims" => [%{"text" => "Claim: #{excerpt}", "excerpt" => excerpt}]}
        else
          %{"questions" => []}
        end
      end)

      id = ingest(w, text)
      {:ok, _} = RunImports.run(w.d)

      half = OMap.get(db(w).imports, id)
      assert half.next_segment == 1

      # the shape of a job saved before this change
      for s <- half.segments, do: assert(Map.keys(s) == [:text])

      :atomics.put(down, 1, 1)
      {:ok, %{finished: [^id]}} = RunImports.run(w.d)
      job = OMap.get(db(w).imports, id)

      for {excerpt, position} <- Enum.with_index([@p1, @p2, @p3]) do
        assert [%{position: ^position}] =
                 w.d.fragments.linked(w.d.scope, claim_of(w, excerpt).id)
      end

      assert job.status == :done
    end
  end

  describe "the page in an answer" do
    test "EV13 get_claim and search give the page when there is one and omit it when not" do
      for {reader, content, page} <- [
            {PagedReader, "Intro.\fBeta rule applies to walls.", 2},
            {PlainTextReader, "Intro.\n\nBeta rule applies to walls.", nil}
          ] do
        w = world(%{}, reader)
        extracting(w, %{0 => ["Beta rule applies to walls."]})
        import!(w, content)
        [claim] = claims(w)

        {:ok, %{evidence: [evidence]}} =
          GetClaim.run(w.d, "marta", %{id: claim.id, include_evidence: true})

        assert Map.get(evidence.document, :page) == page
        assert Map.has_key?(evidence.document, :page) == (page != nil)

        {:ok, %{evidence: [found | _]}} =
          Search.run(w.d, "marta", %{question: evidence.text})

        assert Map.get(found.document, :page) == page
        assert Map.has_key?(found.document, :page) == (page != nil)
      end
    end
  end
end
