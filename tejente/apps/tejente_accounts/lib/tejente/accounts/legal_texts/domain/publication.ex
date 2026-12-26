defmodule Tejente.Accounts.LegalTexts.Domain.Publication do
  @moduledoc """
  LT2, LT3: one publication of the legal texts of the instance: the operator, the terms and the privacy policy, who
  published them and when. It is never changed: what is in force is the one with the highest number.

  The English texts are required; a Spanish one that is nil means the English one is read.
  """
  @max_text 50_000
  @max_short 200
  @short [:operator_name, :operator_contact]
  @required @short ++ [:terms_en, :privacy_en]
  @content [:operator_name, :operator_contact, :terms_en, :terms_es, :privacy_en, :privacy_es]

  @email ~r/\A[^\s@<>()\[\],;:"\/]+@[^\s@<>()\[\],;:"\/]+\.[^\s@<>()\[\],;:"\/]+\z/u
  @https ~r/\Ahttps:\/\/[^\s<>"\/?#]+[^\s<>"]*\z/u

  defstruct [:number] ++ @content ++ [:published_by, :published_at]

  @type t :: %__MODULE__{
          number: pos_integer(),
          operator_name: String.t(),
          operator_contact: String.t(),
          terms_en: String.t(),
          terms_es: String.t() | nil,
          privacy_en: String.t(),
          privacy_es: String.t() | nil,
          published_by: String.t(),
          published_at: DateTime.t()
        }

  @type content :: %{atom() => String.t() | nil}
  @type problem :: :required | :format | {:too_long, pos_integer()}

  @doc "The content as it would be kept: line ends and outer spaces normalised. Or what is wrong, field by field."
  @spec draft(map()) :: {:ok, content()} | {:error, {:invalid_fields, keyword(problem())}}
  def draft(input) do
    content = Map.new(@content, &{&1, clean(input[&1])})

    case for(field <- @content, problem = problem(field, content[field]), do: {field, problem}) do
      [] -> {:ok, content}
      problems -> {:error, {:invalid_fields, problems}}
    end
  end

  @spec new(content(), pos_integer(), String.t(), DateTime.t()) :: t()
  def new(content, number, published_by, published_at) do
    struct!(
      __MODULE__,
      Map.merge(content, %{
        number: number,
        published_by: published_by,
        published_at: published_at
      })
    )
  end

  @doc "Whether `publication` already says `content`."
  @spec same?(t(), content()) :: boolean()
  def same?(publication, content), do: Map.take(publication, @content) == content

  # a browser sends the lines of a text area ending in CR LF
  defp clean(value) when is_binary(value) do
    if String.valid?(value) do
      case value |> String.replace(~r/\r\n?/, "\n") |> String.trim() do
        "" -> nil
        text -> text
      end
    else
      value
    end
  end

  defp clean(_value), do: nil

  defp problem(field, nil), do: if(field in @required, do: :required)

  defp problem(field, value) do
    max = if field in @short, do: @max_short, else: @max_text

    cond do
      not storable?(value) -> :format
      longer?(value, max) -> {:too_long, max}
      not shaped?(field, value) -> :format
      true -> nil
    end
  end

  # the limits count code points, as the database does: one character on screen may be many of them. A code point
  # takes one to four bytes, so most values are settled by their size
  defp longer?(value, max),
    do: byte_size(value) > max * 4 or (byte_size(value) > max and code_points(value, 0) > max)

  defp code_points(<<_::utf8, rest::binary>>, count), do: code_points(rest, count + 1)
  defp code_points(<<>>, count), do: count

  defp storable?(value), do: String.valid?(value) and not String.contains?(value, <<0>>)

  defp shaped?(:operator_contact, value), do: contact?(value)
  defp shaped?(:operator_name, value), do: not (value =~ ~r/\R/)
  defp shaped?(_text, _value), do: true

  defp contact?(value), do: value =~ @email or value =~ @https
end
