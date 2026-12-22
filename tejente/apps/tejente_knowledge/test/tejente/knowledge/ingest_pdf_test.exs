defmodule Tejente.Knowledge.IngestPdfTest do
  @moduledoc """
  EV14, IN19 and IN20: what `ingest` does with a PDF, read by the reader of the server.
  """
  use ExUnit.Case, async: true

  import Tejente.Knowledge.Test.Fixture

  alias Tejente.Knowledge.History.Application.ListActivity
  alias Tejente.Knowledge.Ingest.Application.{Ingest, ListImports, RunImports}
  alias Tejente.Knowledge.Shared.Domain.TargetKind
  alias Tejente.Knowledge.Shared.Infrastructure.FileReader
  alias Tejente.Knowledge.Test.InMemory.Env
  alias Tejente.Knowledge.Test.InMemory.{OMap, ScriptedLlm}

  @fixtures Path.expand("../../fixtures/pdf", __DIR__)
  @roofs "Roofs use a 1.5 mm EPDM membrane."
  @doors "Doors open towards the exit."

  # A reader that fails for now and would read later: what is retried.
  defmodule BusyReader do
    @behaviour Tejente.Knowledge.Shared.Domain.Ports.DocumentReader
    @impl true
    def types, do: [{"application/pdf", ".pdf"}]
    @impl true
    def check(_, _), do: :ok
    @impl true
    def read(_, _), do: {:error, :busy}
  end

  # A reader of a file whose content is its number of pages.
  defmodule PagedReader do
    @behaviour Tejente.Knowledge.Shared.Domain.Ports.DocumentReader
    @impl true
    def types, do: [{"application/pdf", ".pdf"}]
    @impl true
    def check(pages, _), do: {:ok, %{pages: String.to_integer(pages)}}
    @impl true
    def read(_, _), do: {:error, :no_text}
  end

  defp world(config \\ %{}, reader \\ FileReader) do
    w = Tejente.Knowledge.Test.Fixture.setup(config: Map.merge(%{suggest_links: :off}, config))
    w = %{w | d: %{w.d | reader: reader}}

    ScriptedLlm.respond(w.env, fn req ->
      if String.starts_with?(req.system, "You extract atomic"),
        do: %{"claims" => claims_in(req.prompt)},
        else: %{"questions" => []}
    end)

    w
  end

  defp claims_in(prompt) do
    for e <- [@roofs, @doors],
        String.contains?(prompt, e),
        do: %{"text" => "Claim: #{e}", "excerpt" => e}
  end

  defp pdf(name, media_type \\ "application/pdf"),
    do: %{
      content: File.read!(Path.join(@fixtures, name <> ".pdf")),
      name: name <> ".pdf",
      media_type: media_type
    }

  defp send_file(w, file) do
    Ingest.run(w.d, "marta", %{
      request_id: req(),
      area: "projects",
      source: %{location: "drive://#{file.name}", file: file}
    })
  end

  defp import!(w, file) do
    {:ok, %{status: :queued, job_id: id}} = send_file(w, file)
    {:ok, result} = RunImports.run(w.d)
    {OMap.get(db(w).imports, id), result}
  end

  defp notices(w, recipient),
    do: for(n <- db(w).outbox, n.recipient == recipient, do: n.summary)

  defp pages_cited(w) do
    for c <- OMap.values(db(w).claims), into: %{} do
      {c.source.excerpt, Enum.map(w.d.fragments.linked(w.d.scope, c.id), & &1.page)}
    end
  end

  test "EV14 a PDF of two pages gives claims that cite page 1 and page 2" do
    w = world()
    {job, _} = import!(w, pdf("two-pages"))

    assert job.status == :done
    assert job.counts.proposed == 2
    assert pages_cited(w) == %{@roofs => [1], @doors => [2]}
    refute Map.has_key?(job.counts, :pages_without_text)
  end

  test "EV14 an empty or generic media type is told by the extension of the name" do
    for media_type <- ["", "application/octet-stream"] do
      w = world()
      {job, _} = import!(w, pdf("two-pages", media_type))
      assert job.status == :done
      assert job.media_type == "application/pdf"
    end

    w = world()

    assert {:error, %{code: :unsupported_media_type}} =
             send_file(w, %{content: "x", name: "a.bin", media_type: ""})
  end

  test "IN19 what will not be read is refused at the call: no document, no job" do
    cases = [
      {pdf("password"), :pdf_password},
      {pdf("damaged"), :pdf_damaged},
      {pdf("not-a-pdf"), :file_not_pdf},
      {pdf("four-pages"), :pdf_too_many_pages},
      {%{content: "x", name: "a.png", media_type: "image/png"}, :unsupported_media_type}
    ]

    for {file, code} <- cases do
      w = world(%{ingest_max_pages: 3})
      assert {:error, %{code: ^code, message: message}} = send_file(w, file), "#{file.name}"
      assert message =~ ~r/:|split|convert/, message

      assert OMap.values(db(w).imports) == []
      assert w.d.documents.list(w.d.scope, %{}) == []
      assert event_types(w) == []
    end

    w = world(%{ingest_max_pages: 4})
    assert {:ok, %{status: :queued}} = send_file(w, pdf("four-pages"))
  end

  test "IN19 by default a document of 100 pages is accepted and one of 101 is refused at the call" do
    paged = fn pages -> %{content: pages, name: "a.pdf", media_type: "application/pdf"} end

    w = world(%{}, PagedReader)

    assert {:error, %{code: :pdf_too_many_pages, message: message}} =
             send_file(w, paged.("101"))

    assert message =~ "at most 100"
    assert OMap.values(db(w).imports) == []

    assert {:ok, %{status: :queued}} = send_file(w, paged.("100"))
  end

  test "IN19 pre_extracted claims need no check of the file sent with them" do
    w = world()
    excerpt = "Roofs use a membrane."

    assert {:ok, %{status: :queued}} =
             Ingest.run(w.d, "marta", %{
               request_id: req(),
               area: "projects",
               mode: :pre_extracted,
               source: %{location: "drive://p", file: pdf("password")},
               claims: [
                 %{
                   text: excerpt,
                   excerpt: excerpt,
                   excerpt_fingerprint: TargetKind.fingerprint(excerpt)
                 }
               ]
             })
  end

  test "IN20 a scan fails at the first attempt, stays in custody and its sender is told" do
    w = world()
    {job, result} = import!(w, pdf("scan"))

    assert result.failed == [job.id]
    assert job.status == :failed
    assert job.attempts == 1
    assert job.error =~ "probably a scan"
    assert job.error =~ "stays in custody"
    assert job.counts.failure == %{code: :pdf_no_text}
    assert [_document] = w.d.documents.list(w.d.scope, %{})

    assert [summary] = notices(w, "marta")
    assert summary =~ "Import of drive://scan.pdf failed: The PDF has no text"
    assert "ImportFailed" in event_types(w)

    # it is not run again
    assert {:ok, %{failed: [], pending: [], finished: []}} = RunImports.run(w.d)

    {:ok, %{items: items}} = ListActivity.run(w.d, "marta", %{scope: :network}, %{})
    for %{verb: :imported} = item <- items, do: assert(item.result == :no)
  end

  test "IN20 an error that may pass is retried, and its sender is told when the job fails" do
    w = world(%{max_import_attempts: 3}, BusyReader)
    {job, _} = import!(w, pdf("two-pages"))
    assert {job.status, job.attempts} == {:running, 1}
    assert notices(w, "marta") == []

    {:ok, _} = RunImports.run(w.d)
    {:ok, %{failed: [id]}} = RunImports.run(w.d)
    job = OMap.get(db(w).imports, id)

    assert {job.status, job.attempts} == {:failed, 3}
    assert [summary] = notices(w, "marta")
    assert summary =~ "The server is reading other documents"
  end

  test "IN20 a scan whose sender is gone fails after one run and does not stop the queue" do
    w = world()
    {:ok, %{job_id: scan}} = send_file(w, pdf("scan"))

    {:ok, %{job_id: next}} =
      Ingest.run(w.d, "pedro", %{
        request_id: req(),
        area: "projects",
        source: %{location: "drive://two", file: pdf("two-pages")}
      })

    Env.update_net(w.d.scope, &Map.update!(&1, :actors, fn a -> Map.delete(a, "marta") end))

    assert {:ok, %{failed: [^scan], finished: [^next]}} = RunImports.run(w.d)

    job = OMap.get(db(w).imports, scan)
    assert {job.status, job.attempts} == {:failed, 1}
    assert job.counts.failure == %{code: :pdf_no_text}
    assert notices(w, "marta") == []
    assert "ImportFailed" in event_types(w)
  end

  test "IN19 a file queued before the limit was lowered fails at once" do
    w = world()
    {:ok, %{job_id: id}} = send_file(w, pdf("four-pages"))
    w = %{w | d: %{w.d | config: %{w.d.config | ingest_max_pages: 2}}}
    {:ok, %{failed: [^id]}} = RunImports.run(w.d)

    assert OMap.get(db(w).imports, id).counts.failure ==
             %{code: :pdf_too_many_pages, pages: 4, max: 2}
  end

  test "EV14 a page without text is named in the result of the import and in its notice" do
    w = world()
    {job, _} = import!(w, pdf("blank-page"))

    assert job.status == :done
    assert job.counts.pages_without_text == [2]
    assert pages_cited(w) == %{@roofs => [1], @doors => [3]}

    {:ok, %{imports: [listed]}} = ListImports.run(w.d, "marta", %{})
    assert listed.counts.pages_without_text == [2]
    assert Enum.any?(notices(w, "marta"), &(&1 =~ "Pages without text, not read: 2."))
  end
end
