defmodule TejenteWeb.FormInput do
  @moduledoc """
  What a person types in a form, as the core takes it (FM27): a submission takes a number as a number and
  yes or no as a boolean, so the page converts them and says beside the field when it cannot. It also
  shows a stored value as text (FM30). Nothing here knows who types: the public page of SPRINT-168 can use
  it too.

  `fields` are those a use case of forms gives; `typed` is text by field key.
  """
  use Gettext, backend: TejenteWeb.Gettext

  alias Tejente.Knowledge.Forms.Application.Check
  alias TejenteWeb.Format

  @digits 30

  @doc "`{data, problems}`: the values to send, and what is wrong by field key."
  @spec read([map()], map()) :: {map(), %{String.t() => :required | :invalid}}
  def read(fields, typed) do
    converted = Map.new(fields, &{&1.key, convert(&1.type, typed[&1.key])})
    data = for {key, {:ok, value}} <- converted, value != nil, into: %{}, do: {key, value}
    {readable, unreadable} = Enum.split_with(fields, &(converted[&1.key] != :error))
    problems = Map.new(unreadable, &{&1.key, :invalid})
    {data, Map.merge(Check.run(readable, data), problems)}
  end

  @doc """
  What is kept of what was typed when the fields change (FM28): the values of the fields that are still the
  same, and those that the new field takes.
  """
  @spec keep([map()], [map()], map()) :: map()
  def keep(old, new, typed) do
    for field <- new, value = typed[field.key], fits?(field, old, value), into: %{} do
      {field.key, value}
    end
  end

  defp fits?(field, old, value) do
    field in old or
      (String.trim(value) != "" and elem(read([field], %{field.key => value}), 1) == %{})
  end

  defp convert(_type, nil), do: {:ok, nil}

  defp convert(type, text) do
    case {type, String.trim(text)} do
      {_, ""} -> {:ok, nil}
      {:number, number} -> number(number)
      {:yes_no, "true"} -> {:ok, true}
      {:yes_no, "false"} -> {:ok, false}
      {:yes_no, _} -> :error
      _ -> {:ok, text}
    end
  end

  # `1,000` in English and `1.000` in Spanish are a thousand to who types them and one to a parser, so
  # they are refused instead of guessed
  defp number(text) do
    cond do
      Regex.match?(thousands(Gettext.get_locale(TejenteWeb.Gettext)), text) -> :error
      Regex.match?(~r/\A[+-]?\d{1,#{@digits}}\z/, text) -> {:ok, String.to_integer(text)}
      Regex.match?(decimal(), text) -> float(String.replace(text, ",", "."))
      true -> :error
    end
  end

  defp decimal,
    do: ~r/\A[+-]?\d{1,30}([.,]\d{1,30})?([eE][+-]?\d{1,3})?\z/

  defp thousands("es"), do: ~r/\A[+-]?[1-9]\d{0,2}(\.\d{3})+([,]\d+)?\z/
  defp thousands(_), do: ~r/\A[+-]?[1-9]\d{0,2}(,\d{3})+([.]\d+)?\z/

  defp float(text) do
    case Float.parse(text) do
      {number, ""} -> {:ok, number}
      _ -> :error
    end
  end

  @doc "`show/1` knowing the type of its field: a date is written as the language writes it."
  @spec show(term(), atom()) :: String.t()
  def show(value, :date) when is_binary(value) do
    case Date.from_iso8601(value) do
      {:ok, date} -> Format.date(date)
      {:error, _} -> value
    end
  end

  def show(value, _type), do: show(value)

  @doc "A stored value as the text a person reads. It never changes what is stored."
  @spec show(term()) :: String.t()
  def show(nil), do: "—"
  def show(true), do: gettext("Yes")
  def show(false), do: gettext("No")
  def show(value) when is_integer(value), do: integer(value)
  def show(value) when is_float(value), do: value |> Float.to_string() |> localized()
  def show(value) when is_binary(value), do: value

  # a number stored with an exponent comes back with all its digits: past 21 they are written short
  defp integer(value) do
    case value |> abs() |> Integer.to_string() do
      digits when byte_size(digits) <= 21 ->
        Integer.to_string(value)

      <<first::binary-size(1), rest::binary>> = digits ->
        significant = String.trim_trailing(rest, "0")
        kept = String.slice(significant, 0, 16)
        mantissa = if kept == "", do: first, else: localized(first <> "." <> kept)
        sign = if value < 0, do: "-", else: ""
        about = if kept == significant, do: "", else: "≈ "
        about <> sign <> mantissa <> "e#{byte_size(digits) - 1}"
    end
  end

  defp localized(text) do
    if Gettext.get_locale(TejenteWeb.Gettext) == "es",
      do: String.replace(text, ".", ","),
      else: text
  end
end
