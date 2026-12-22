defmodule Tejente.Knowledge.PdfOutputLimitTest do
  # EV15 (ADR-099): the text read from a PDF has the limit of the server, not one set by a test. It puts a
  # fake `pdftotext` in the configuration, which every PDF test reads: not async.
  use ExUnit.Case, async: false

  import Tejente.Knowledge.Test.Fixture, only: [req: 0, db: 1, event_types: 1]

  alias Tejente.Knowledge.Ingest.Application.{Ingest, RunImports}
  alias Tejente.Knowledge.Shared.Infrastructure.{FileReader, PdfReader}
  alias Tejente.Knowledge.Test.InMemory.OMap

  @limit 5_000_000
  @fixture Path.expand("../../fixtures/pdf/two-pages.pdf", __DIR__)

  setup do
    config = Application.get_env(:tejente_knowledge, PdfReader)
    root = Path.join(System.tmp_dir!(), "output-limit-#{System.unique_integer([:positive])}")
    File.mkdir_p!(root)

    on_exit(fn ->
      Application.put_env(:tejente_knowledge, PdfReader, config)
      File.rm_rf!(root)
    end)

    %{config: config, root: root, content: File.read!(@fixture)}
  end

  # a `pdftotext` that writes this many letters
  defp writes(bytes, ctx) do
    path = Path.join(ctx.root, "pdftotext-#{bytes}")
    File.write!(path, "#!/bin/sh\nhead -c #{bytes} /dev/zero | tr '\\0' a\n")
    File.chmod!(path, 0o700)
    config = ctx.config |> Keyword.put(:pdftotext, path) |> Keyword.delete(:read)
    Application.put_env(:tejente_knowledge, PdfReader, config)
  end

  test "EV15 text of 5 MB is read, and one byte more is too much", ctx do
    writes(@limit, ctx)

    assert {:ok, [%{page: 1, text: text}], _} = PdfReader.read(ctx.content, "application/pdf")
    assert byte_size(text) == @limit

    writes(@limit + 1, ctx)
    assert {:error, :too_much_text} = PdfReader.read(ctx.content, "application/pdf")
  end

  test "IN20 a PDF with too much text fails at the first attempt and its sender is told", ctx do
    w = Tejente.Knowledge.Test.Fixture.setup(config: %{suggest_links: :off})
    w = %{w | d: %{w.d | reader: FileReader}}
    writes(@limit + 1, ctx)

    file = %{content: ctx.content, name: "big.pdf", media_type: "application/pdf"}

    {:ok, %{status: :queued, job_id: id}} =
      Ingest.run(w.d, "marta", %{
        request_id: req(),
        area: "projects",
        source: %{location: "drive://big.pdf", file: file}
      })

    assert {:ok, %{failed: [^id]}} = RunImports.run(w.d)

    job = OMap.get(db(w).imports, id)
    assert {job.status, job.attempts} == {:failed, 1}
    assert job.error =~ "holds too much text to be read: split it"
    assert job.counts.failure == %{code: :pdf_too_much_text}
    assert [_document] = w.d.documents.list(w.d.scope, %{})
    assert "ImportFailed" in event_types(w)

    assert [summary] = for(n <- db(w).outbox, n.recipient == "marta", do: n.summary)
    assert summary =~ "Import of drive://big.pdf failed: The PDF holds too much text"

    # it is not run again
    assert {:ok, %{failed: [], pending: [], finished: []}} = RunImports.run(w.d)
  end
end
