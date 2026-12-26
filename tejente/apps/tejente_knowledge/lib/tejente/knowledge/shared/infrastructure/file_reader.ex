defmodule Tejente.Knowledge.Shared.Infrastructure.FileReader do
  @moduledoc """
  The reader of the server: each media type goes to the reader that lists it (text and Markdown, or PDF).
  """
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.DocumentReader

  alias Tejente.Knowledge.Shared.Infrastructure.{PdfReader, TextReader}

  @readers [TextReader, PdfReader]

  @impl true
  def types, do: Enum.flat_map(@readers, & &1.types())

  @impl true
  def check(content, media_type),
    do: with_reader(media_type, & &1.check(content, media_type))

  @impl true
  def read(content, media_type),
    do: with_reader(media_type, & &1.read(content, media_type))

  defp with_reader(media_type, fun) do
    case Enum.find(@readers, &List.keymember?(&1.types(), media_type, 0)) do
      nil -> {:error, {:unsupported_media_type, media_type}}
      reader -> fun.(reader)
    end
  end
end
