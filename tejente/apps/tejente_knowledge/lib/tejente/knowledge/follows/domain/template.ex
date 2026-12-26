defmodule Tejente.Knowledge.Follows.Domain.Template do
  @moduledoc """
  The own title and body of an event of a subscription (WF49, ADR-125): plain text with fields in double
  braces. Pure. No HTML, conditions or loops: a text is split once and each field is replaced by its value, so
  a value with braces stays as it is.
  """

  @fields ~w(workflow.name case.name case.id phase phase.previous work.title work.state work.outcome assignee
             actor reason area link date summary)
  @field ~r/\{\{[^{}]*\}\}/u

  @max_title 200
  @max_body 4000
  # a letter takes any number of combining marks, so the length alone does not bound the size
  @bytes_per_character 4

  @line_ends ~r/\r\n|[\r\x{0085}\p{Zl}\p{Zp}]/u
  # control characters and the ones that reorder what is read; a new line and a tab stay
  @unwanted ~r/(?![\n\t])[\p{Cc}\x{202A}-\x{202E}\x{2066}-\x{2069}]/u

  @doc "Every field there is; `Events` says which each event has."
  def fields, do: @fields

  def max_title, do: @max_title
  def max_body, do: @max_body

  @doc "`text` with one kind of line end and no control or reordering characters."
  @spec clean(String.t()) :: String.t()
  def clean(text), do: text |> String.replace(@line_ends, "\n") |> String.replace(@unwanted, "")

  @doc "The most bytes a text of `max` characters may take."
  def max_bytes(max), do: max * @bytes_per_character

  @doc "Whether `text` is longer than `max` characters, or than the bytes they may take."
  @spec too_long?(String.t(), pos_integer()) :: boolean()
  def too_long?(text, max),
    do: byte_size(text) > max_bytes(max) or String.length(text) > max

  @doc "The names `text` uses that are not among `allowed`, once each, in order."
  @spec unknown(String.t(), [String.t()]) :: [String.t()]
  def unknown(text, allowed) do
    @field
    |> Regex.scan(text)
    |> Enum.map(fn [field] -> name(field) end)
    |> Enum.reject(&(&1 in allowed))
    |> Enum.uniq()
  end

  @doc """
  `text` with the values of `values` (field name to text) in one pass: `{:text, t}` segments, and `{:link, url}`
  where `{{link}}` stood. A field with no value is left blank.
  """
  @spec fill(String.t(), %{String.t() => String.t() | nil}) :: [{:text | :link, String.t()}]
  def fill(text, values) do
    @field
    |> Regex.split(text, include_captures: true)
    |> Enum.with_index()
    |> Enum.map(fn
      # the parts alternate: text at even places, a field at odd ones
      {part, at} when rem(at, 2) == 0 -> {:text, part}
      {field, _} -> segment(name(field), values)
    end)
    |> Enum.reject(&match?({_, ""}, &1))
  end

  defp segment("link", %{"link" => url}) when is_binary(url), do: {:link, url}
  defp segment(name, values), do: {:text, values[name] || ""}

  defp name(field), do: field |> binary_part(2, byte_size(field) - 4) |> String.trim()
end
