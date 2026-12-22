defmodule Tejente.Knowledge.Shared.Infrastructure.TextReader do
  @moduledoc """
  Text and Markdown only (AD2, ADR-026): a heading line of any level opens a section. The server
  opens no URL or path of a document.
  """
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.DocumentReader

  @types [{"text/plain", ".txt"}, {"text/markdown", ".md"}]
  @media_types Enum.map(@types, &elem(&1, 0))

  def media_types, do: @media_types

  @impl true
  def types, do: @types

  @impl true
  def check(_content, media_type) when media_type in @media_types, do: :ok
  def check(_content, media_type), do: {:error, {:unsupported_media_type, media_type}}

  @impl true
  def read(content, media_type) when media_type in @media_types do
    if String.valid?(content), do: {:ok, sections(content)}, else: {:error, :not_text}
  end

  def read(_content, media_type), do: {:error, {:unsupported_media_type, media_type}}

  defp sections(content) do
    {found, title, lines} =
      content
      |> String.split(~r/\r?\n/)
      |> Enum.reduce({[], nil, []}, &line/2)

    Enum.reverse(section(title, lines) ++ found)
  end

  defp line(line, {sections, title, lines}) do
    case Regex.run(~r/^\#{1,6}\s+(.*)$/, line) do
      [_, heading] -> {section(title, lines) ++ sections, String.trim(heading), []}
      nil -> {sections, title, [line | lines]}
    end
  end

  defp section(title, lines) do
    case lines |> Enum.reverse() |> Enum.join("\n") |> String.trim() do
      "" -> []
      text -> [if(title, do: %{title: title, text: text}, else: %{text: text})]
    end
  end
end
