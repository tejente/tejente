defmodule Tejente.Knowledge.PdfOutputLimitTest do
  # EV15 (ADR-099): the text read from a PDF has the limit of the server, not one set by a test. It puts a
  # fake `pdftotext` in the configuration, which every PDF test reads: not async.
  use ExUnit.Case, async: false

  alias Tejente.Knowledge.Shared.Infrastructure.PdfReader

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
end
