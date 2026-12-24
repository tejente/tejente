defmodule TejenteWeb.Legal do
  @moduledoc """
  AUTH17, OR2: the terms of use and the privacy policy, which the instance writes: `terms.md` and `privacy.md` in the
  folder of `TEJENTE_LEGAL_DIR`, and `terms.es.md` or `privacy.en.md` beside them for one language. They are read on
  each visit, so changing them needs no restart. Of Markdown they take headings, lists, paragraphs, `**bold**` and
  links; anything else is shown as it is written, and never as HTML.

  `config :tejente_web, #{inspect(__MODULE__)}, dir:`
  """
  @type document :: :terms | :privacy
  @type inline :: {:text | :bold, String.t()} | {:link, String.t(), String.t()}
  @type block :: {:h2 | :h3 | :p, [inline()]} | {:ul, [[inline()]]}

  @inline ~r/\*\*(?<bold>[^*]+)\*\*|\[(?<label>[^\]]+)\]\((?<href>(?:https?:\/\/|mailto:)[^\s)]+)\)/

  @doc "Whether both have a text for whoever reads any language."
  @spec published?() :: boolean()
  def published?, do: Enum.all?([:terms, :privacy], &(read("#{&1}.md") != nil))

  @doc "The text in `locale`, or in the language of the instance; nil when there is none."
  @spec blocks(document(), String.t()) :: [block()] | nil
  def blocks(document, locale) when document in [:terms, :privacy] do
    text = read("#{document}.#{locale}.md") || read("#{document}.md")
    text && parse(text)
  end

  defp read(name) do
    with dir when is_binary(dir) <- Application.get_env(:tejente_web, __MODULE__, [])[:dir],
         {:ok, text} <- File.read(Path.join(dir, name)),
         true <- String.valid?(text) and String.trim(text) != "" do
      text
    else
      _ -> nil
    end
  end

  defp parse(text) do
    text
    |> String.split(~r/\R/)
    |> Enum.map(&String.trim/1)
    |> Enum.chunk_by(&kind/1)
    |> Enum.flat_map(&block(kind(hd(&1)), &1))
  end

  defp kind(""), do: :blank
  defp kind("#" <> _ = line), do: if(line =~ ~r/^#+ /, do: :heading, else: :p)
  defp kind("- " <> _), do: :ul
  defp kind("* " <> _), do: :ul
  defp kind(_), do: :p

  defp block(:blank, _), do: []
  defp block(:p, lines), do: [{:p, lines |> Enum.join(" ") |> inline()}]
  defp block(:ul, lines), do: [{:ul, Enum.map(lines, &inline(String.slice(&1, 2..-1//1)))}]
  # the page has its own title: whatever the level, a heading is below it
  defp block(:heading, lines), do: Enum.map(lines, &heading/1)

  defp heading(line) do
    [marks, title] = String.split(line, " ", parts: 2)
    {if(String.length(marks) <= 2, do: :h2, else: :h3), inline(String.trim(title))}
  end

  defp inline(text) do
    @inline
    |> Regex.split(text, include_captures: true, trim: true)
    |> Enum.map(fn part ->
      case Regex.named_captures(@inline, part) do
        %{"href" => href, "label" => label} when href != "" -> {:link, label, href}
        %{"bold" => bold} when bold != "" -> {:bold, bold}
        _ -> {:text, part}
      end
    end)
  end
end
