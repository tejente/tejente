defmodule Tejente.Knowledge.Shared.Infrastructure.PdfReader do
  @moduledoc """
  PDF files that carry text (ADR-099), read with `pdfinfo` and `pdftotext` of Poppler, each in its own
  process through `ProgramRunner`. One section per page with text, with the position of the page in the
  file; the pages without text are told apart. No password is ever given.

  `config :tejente_knowledge, #{inspect(__MODULE__)}`: `:pdfinfo` and `:pdftotext` (absolute paths),
  and `:check` and `:read`, the limits of each run (see `ProgramRunner`).
  """
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.DocumentReader

  alias Tejente.Knowledge.Shared.Domain.PageCleaning
  alias Tejente.Knowledge.Shared.Infrastructure.ProgramRunner

  @media_type "application/pdf"

  @check %{
    timeout_ms: 10_000,
    cpu_seconds: 10,
    memory_bytes: 1_073_741_824,
    output_bytes: 1_000_000,
    wait_ms: 10_000
  }
  @read %{
    timeout_ms: 60_000,
    cpu_seconds: 60,
    memory_bytes: 1_073_741_824,
    output_bytes: 20_000_000,
    wait_ms: 30_000
  }

  @impl true
  def types, do: [{@media_type, ".pdf"}]

  @impl true
  def check(content, @media_type) do
    if signature?(content), do: info(content), else: {:error, :not_a_pdf}
  end

  def check(_content, media_type), do: {:error, {:unsupported_media_type, media_type}}

  @impl true
  def read(content, @media_type) do
    with {:ok, %{pages: count}} <- check(content, @media_type),
         {:ok, text} <- text(content) do
      sections(text, count)
    end
  end

  def read(_content, media_type), do: {:error, {:unsupported_media_type, media_type}}

  # Readers of PDF accept some bytes before the header, within the first kilobyte.
  defp signature?(content) do
    :binary.match(binary_part(content, 0, min(byte_size(content), 1024)), "%PDF-") != :nomatch
  end

  defp info(content) do
    # it says on the error output why it cannot open a file, and nothing it writes becomes text
    args = &["-enc", "UTF-8", &1]

    case run(:pdfinfo, content, limits(:check, @check), args, stderr: :merge) do
      {:ok, 0, output} ->
        page_count(output)

      {:ok, status, _output} when status > 100 ->
        {:error, :unreadable}

      {:ok, _status, output} ->
        if String.contains?(output, "Incorrect password"),
          do: {:error, :password},
          else: {:error, :damaged}

      error ->
        failure(error)
    end
  end

  # The title and other words of the document are printed before the count: the last line wins.
  defp page_count(output) do
    case Regex.scan(~r/^Pages:\s+(\d+)\s*$/m, output) |> List.last() do
      [_, count] -> {:ok, %{pages: String.to_integer(count)}}
      nil -> {:error, :damaged}
    end
  end

  # Only the output is the text: what it says on the error output is thrown away.
  defp text(content) do
    args = &["-q", "-layout", "-enc", "UTF-8", "-eol", "unix", &1, "-"]

    case run(:pdftotext, content, limits(:read, @read), args) do
      {:ok, 0, output} -> {:ok, String.replace_invalid(output, "")}
      {:ok, 1, _output} -> {:error, :damaged}
      {:ok, _status, _output} -> {:error, :unreadable}
      error -> failure(error)
    end
  end

  defp failure({:error, :output_too_large}), do: {:error, :too_much_text}
  defp failure({:error, :busy}), do: {:error, :busy}
  defp failure({:error, :unavailable}), do: {:error, :reader_unavailable}
  defp failure({:error, _timeout_or_failed}), do: {:error, :unreadable}

  defp sections(text, count) do
    # every page ends with a form feed
    pages = text |> String.split("\f") |> Enum.take(count) |> PageCleaning.clean()

    sections =
      for {page, number} <- Enum.with_index(pages, 1), page != "", do: %{page: number, text: page}

    empty = for {"", number} <- Enum.with_index(pages, 1), do: number

    if sections == [],
      do: {:error, :no_text},
      else: {:ok, sections, %{pages: count, pages_without_text: empty}}
  end

  defp run(program, content, limits, args, opts \\ []) do
    case Keyword.get(config(), program) do
      path when is_binary(path) -> ProgramRunner.run(path, args, content, limits, opts)
      nil -> {:error, :unavailable}
    end
  end

  defp limits(key, default), do: Map.merge(default, Map.new(Keyword.get(config(), key, [])))

  defp config, do: Application.get_env(:tejente_knowledge, __MODULE__, [])
end
