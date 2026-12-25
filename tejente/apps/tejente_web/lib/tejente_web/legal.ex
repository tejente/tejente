defmodule TejenteWeb.Legal do
  @moduledoc """
  AUTH17, OR2, LT1: the terms of use and the privacy policy as they are shown. They are the last publication of
  the instance (`accounts`); until there is one, the default texts of `priv/legal/`, in English. Spanish is
  optional in each document: without it the English one is shown.

  `{{operator}}` and `{{contact}}` are replaced when a text is shown. Of Markdown a text takes headings, lists,
  paragraphs, `**bold**` and links; anything else is shown as it is written, and never as HTML. The replacement
  happens after the Markdown is read, so a name or a contact is only ever text.
  """
  alias Tejente.Accounts.LegalTexts.Application.CurrentPublication

  @documents [:terms, :privacy]
  @default_operator "the operator of this server"
  @default_contact "a contact not published yet"
  @placeholders ~r/\{\{(operator|contact)\}\}/

  @type document :: :terms | :privacy
  @type inline :: {:text | :bold, String.t()} | {:link, String.t(), String.t()}
  @type block :: {:h2 | :h3 | :p, [inline()]} | {:ul, [[inline()]]}
  @type source :: %{text: String.t(), locale: String.t()}

  @inline ~r/\*\*(?<bold>[^*]+)\*\*|\[(?<label>[^\]]+)\]\((?<href>(?:https?:\/\/|mailto:)[^\s)]+)\)/

  @doc "The publication in force, or nil while the instance has not published."
  def current do
    {:ok, publication} = CurrentPublication.run(%{})
    publication
  end

  @doc "Whether the instance has published its own texts (OR2)."
  @spec published?() :: boolean()
  def published?, do: current() != nil

  @doc "The default text of a document, with its placeholders."
  @spec default_text(document()) :: String.t()
  def default_text(document) when document in @documents,
    do: File.read!(Application.app_dir(:tejente_web, "priv/legal/#{document}.md"))

  @doc "The page of `document` for a reader of `locale`: its blocks and whether the instance published it."
  @spec page(document(), String.t()) :: %{blocks: [block()], published?: boolean()}
  def page(document, locale) when document in @documents do
    publication = current()
    %{text: text} = source(publication, document, locale)
    {operator, contact} = operator(publication)
    %{blocks: blocks(text, operator, contact), published?: publication != nil}
  end

  @doc """
  What a reader of `locale` is shown now: the number of the publication (nil for the default), both texts with
  the operator in place and the language of each one, and a hash of the two, which also tells which default
  text it was.
  """
  @spec shown(String.t()) :: %{
          number: pos_integer() | nil,
          terms: source(),
          privacy: source(),
          hash: String.t()
        }
  def shown(locale) do
    publication = current()
    {operator, contact} = operator(publication)

    [terms, privacy] =
      for document <- @documents do
        source = source(publication, document, locale)
        %{source | text: fill(source.text, operator, contact)}
      end

    hash = :crypto.hash(:sha256, [terms.text, 0, privacy.text]) |> Base.encode16(case: :lower)

    %{number: publication && publication.number, terms: terms, privacy: privacy, hash: hash}
  end

  @doc "The blocks of a text with the operator in place; the preview of the settings uses it too."
  @spec blocks(String.t(), String.t(), String.t()) :: [block()]
  def blocks(text, operator, contact) do
    fill = &fill(&1, operator, contact)

    text
    |> parse()
    |> Enum.map(fn
      {:ul, items} -> {:ul, Enum.map(items, &filled(&1, fill))}
      {kind, parts} -> {kind, filled(parts, fill)}
    end)
  end

  @doc "The name and contact to put in the texts: those of `publication`, or the words of the default."
  @spec operator(map() | nil) :: {String.t(), String.t()}
  def operator(nil), do: {@default_operator, @default_contact}
  def operator(%{operator_name: name, operator_contact: contact}), do: {name, contact}

  defp source(nil, document, _locale), do: %{text: default_text(document), locale: "en"}

  defp source(publication, document, locale) do
    case {locale, Map.fetch!(publication, :"#{document}_es")} do
      {"es", text} when is_binary(text) -> %{text: text, locale: "es"}
      _ -> %{text: Map.fetch!(publication, :"#{document}_en"), locale: "en"}
    end
  end

  # one pass: a name that says `{{contact}}` stays as written
  defp fill(text, operator, contact) do
    Regex.replace(@placeholders, text, fn
      _, "operator" -> operator
      _, "contact" -> contact
    end)
  end

  defp filled(parts, fill) do
    Enum.map(parts, fn
      {:link, label, href} -> {:link, fill.(label), fill.(href)}
      {kind, text} -> {kind, fill.(text)}
    end)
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
