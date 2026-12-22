defmodule Tejente.Knowledge.Shared.Application.ReadingError do
  @moduledoc """
  Why a file is not read, said to whoever sent it (ADR-099). `details.reading` is `:permanent` when
  reading the same file again would end the same way, and `:temporary` otherwise.
  """
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @doc "The error of a reader's `reason`."
  @spec new(term()) :: DomainError.t()
  def new({:unsupported_media_type, _}) do
    error(
      :unsupported_media_type,
      "Only text, Markdown and PDF can be ingested: convert the file to one of them"
    )
  end

  def new(:not_text),
    do: error(:not_text, "The file is not UTF-8 text: save it as UTF-8 and send it again")

  def new(:not_a_pdf) do
    error(
      :file_not_pdf,
      "The file is not a PDF although it says so: send the real PDF, or send the file with its " <>
        "right media type"
    )
  end

  def new(:damaged) do
    error(
      :pdf_damaged,
      "The PDF is damaged and cannot be read: export it again from where it was made and send " <>
        "that copy"
    )
  end

  def new(:password),
    do: error(:pdf_password, "The PDF asks for a password: send a copy saved without one")

  def new(:no_text) do
    error(
      :pdf_no_text,
      "The PDF has no text, it is probably a scan: it stays in custody. Send a copy with text " <>
        "that can be selected"
    )
  end

  def new(:too_much_text) do
    error(
      :pdf_too_much_text,
      "The PDF holds too much text to be read: split it and send the parts"
    )
  end

  def new({:too_many_pages, pages, max}) do
    error(
      :pdf_too_many_pages,
      "The PDF has #{pages} pages and this server reads at most #{max}: split it and send the parts",
      %{pages: pages, max: max}
    )
  end

  def new(:unreadable) do
    temporary(
      :pdf_unreadable,
      "The PDF could not be read within the limits of the server: export it again or split it"
    )
  end

  def new(:busy),
    do:
      temporary(:reader_busy, "The server is reading other documents: send it again in a moment")

  def new(:reader_unavailable),
    do: temporary(:reader_unavailable, "This server cannot read this kind of file now")

  def new(reason),
    do: temporary(:reader_unavailable, "The document could not be read: #{inspect(reason)}")

  defp error(code, message, details \\ %{}),
    do: DomainError.new(code, message, Map.put(details, :reading, :permanent))

  defp temporary(code, message), do: DomainError.new(code, message, %{reading: :temporary})
end
