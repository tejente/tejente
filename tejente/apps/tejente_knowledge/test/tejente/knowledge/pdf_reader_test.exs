defmodule Tejente.Knowledge.PdfReaderTest do
  # EV14/EV15: the real `pdftotext` and `pdfinfo` on invented files (test/fixtures/pdf/make.exs). There is
  # no skip: without Poppler these fail.
  use ExUnit.Case, async: true

  alias Tejente.Knowledge.Shared.Infrastructure.{FileReader, PdfReader}

  @pdf "application/pdf"
  @fixtures Path.expand("../../fixtures/pdf", __DIR__)

  defp file(name), do: File.read!(Path.join(@fixtures, name <> ".pdf"))
  defp read(name), do: PdfReader.read(file(name), @pdf)

  defp words(line), do: String.split(line)

  test "the programs are the ones of the configuration" do
    config = Application.get_env(:tejente_knowledge, PdfReader)

    for key <- [:pdftotext, :pdfinfo] do
      assert Path.type(config[key]) == :absolute
      assert File.exists?(config[key]), "#{config[key]} is missing: install poppler-utils"
    end
  end

  test "EV14 one section per page, with its number" do
    assert {:ok, sections, %{pages: 2, pages_without_text: []}} = read("two-pages")

    assert [%{page: 1, text: "Roofs use a 1.5 mm EPDM membrane."}, %{page: 2, text: second}] =
             sections

    assert second == "Doors open towards the exit."
  end

  test "EV15 each row of a table keeps its values together, and a word cut by a hyphen is joined" do
    assert {:ok, [%{text: text}], _} = read("table")
    rows = text |> String.split("\n", trim: true) |> Enum.map(&words/1)

    assert ["Room", "Material", "Thickness"] in rows
    assert ["Kitchen", "Cork", "30", "mm"] in rows
    assert ["Attic", "Wool", "120", "mm"] in rows
    assert text =~ "Thickness of the insulation"
    refute text =~ "insu-"
  end

  test "EV15 the header and footer repeated on the pages are gone, a line repeated inside stays" do
    assert {:ok, sections, %{pages: 4}} = read("manual")
    assert length(sections) == 4

    for %{text: text} <- sections do
      refute text =~ "Invented Builders Manual"
      refute text =~ "Internal use only"
      assert text =~ "Check the seal every year."
    end

    assert Enum.at(sections, 1).text =~ "Floors are of oak."
  end

  test "EV14 a page without text is told apart and the others keep their numbers" do
    assert {:ok, sections, %{pages: 3, pages_without_text: [2]}} = read("blank-page")
    assert Enum.map(sections, & &1.page) == [1, 3]
  end

  test "EV14 a file with no text at all is refused as a scan" do
    assert {:error, :no_text} = read("scan")
    assert {:ok, %{pages: 2}} = PdfReader.check(file("scan"), @pdf)
  end

  test "IN19 a password, damage and a false PDF are told apart, without text" do
    assert {:error, :password} = PdfReader.check(file("password"), @pdf)
    assert {:error, :password} = read("password")
    assert {:error, :damaged} = PdfReader.check(file("damaged"), @pdf)
    assert {:error, :damaged} = read("damaged")
    assert {:error, :not_a_pdf} = PdfReader.check(file("not-a-pdf"), @pdf)
    assert {:error, :not_a_pdf} = read("not-a-pdf")
  end

  test "EV14 a file that opens without a password is read even if it restricts copying" do
    assert {:ok, [%{text: "Restricted copying, open without a password."}], _} =
             read("restricted")
  end

  test "IN19 the number of pages is the one of the file, whatever its title says" do
    assert {:ok, %{pages: 4}} = PdfReader.check(file("lying-title"), @pdf)
    assert {:ok, %{pages: 4}} = PdfReader.check(file("four-pages"), @pdf)
  end

  test "AD2 the reader of the server takes each type to its reader, and refuses the rest" do
    assert Enum.map(FileReader.types(), &elem(&1, 0)) == ["text/plain", "text/markdown", @pdf]
    assert :ok = FileReader.check("# A", "text/markdown")
    assert {:ok, %{pages: 2}} = FileReader.check(file("two-pages"), @pdf)
    assert {:ok, [%{text: "a"}]} = FileReader.read("a", "text/plain")

    assert {:error, {:unsupported_media_type, "image/png"}} = FileReader.check("x", "image/png")
    assert {:error, {:unsupported_media_type, "image/png"}} = FileReader.read("x", "image/png")
  end

  @tag timeout: 60_000
  test "EV15 a tiny file with one huge line of text is read at once" do
    assert byte_size(file("long-line")) < 1000
    {micros, result} = :timer.tc(fn -> read("long-line") end)

    assert {:ok, [%{page: 1, text: text}], _} = result
    assert byte_size(text) >= 250_000
    assert micros < 20_000_000, "took #{div(micros, 1000)} ms"
  end
end
