defmodule Tejente.Knowledge.Forms.Domain.Values do
  @moduledoc """
  The check of the data of a submission against the fields of a version (FM2-FM4). Nothing is cut: what
  does not fit is refused naming the field. No message repeats what was sent. Pure.
  """
  alias Tejente.Knowledge.Forms.Domain.Field
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @max_bytes 65_536
  @lengths %{short_text: 200, long_text: 5000, email: 254, phone: 40}

  @doc "The data by field key, texts trimmed and empty optional fields left out."
  @spec check([Field.t()], term()) :: {:ok, map()} | {:error, DomainError.t()}
  def check(fields, %{} = data) do
    known = Enum.map(fields, & &1.key)

    if Enum.all?(Map.keys(data), &(&1 in known)) do
      fields |> Enum.reduce(%{}, &take(&1, data, &2)) |> sized()
    else
      error("data has a field the form does not have. Its fields: #{Enum.join(known, ", ")}")
    end
  catch
    {:invalid, message} -> error(message)
  end

  def check(_fields, _data), do: error("data is an object with a value by field key")

  defp take(field, data, acc) do
    case value(field, blank(data[field.key])) do
      nil when field.required -> invalid!(field, "is required")
      nil -> acc
      value -> Map.put(acc, field.key, value)
    end
  end

  defp blank(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      text -> text
    end
  end

  defp blank(value), do: value

  defp value(_field, nil), do: nil

  defp value(%{type: :number} = field, value),
    do: if(is_number(value), do: value, else: invalid!(field, "is a number"))

  defp value(%{type: :yes_no} = field, value),
    do: if(is_boolean(value), do: value, else: invalid!(field, "is true or false"))

  defp value(field, value) when is_binary(value) do
    max = @lengths[field.type]

    cond do
      String.contains?(value, <<0>>) -> invalid!(field, "has a character that cannot be stored")
      max && String.length(value) > max -> invalid!(field, "has at most #{max} characters")
      true -> text(field, value)
    end
  end

  defp value(field, _value), do: invalid!(field, "is a text")

  defp text(%{type: :date} = field, value) do
    case Date.from_iso8601(value) do
      {:ok, _} -> value
      _ -> invalid!(field, "is a date as YYYY-MM-DD")
    end
  end

  defp text(%{type: :option, options: options} = field, value),
    do:
      if(value in options,
        do: value,
        else: invalid!(field, "is one of: #{Enum.join(options, ", ")}")
      )

  defp text(%{type: :email} = field, value),
    do:
      if(Regex.match?(~r/\A[^\s@]+@[^\s@]+\.[^\s@]+\z/u, value),
        do: value,
        else: invalid!(field, "is an e-mail address")
      )

  defp text(%{type: :phone} = field, value) do
    digits = value |> String.replace(~r/\D/, "") |> String.length()

    if Regex.match?(~r/\A\+?[0-9 ().\-]+\z/, value) and digits in 4..20,
      do: value,
      else: invalid!(field, "is a phone number")
  end

  defp text(_field, value), do: value

  defp sized(data) do
    if byte_size(JSON.encode!(data)) <= @max_bytes do
      {:ok, data}
    else
      {key, _} = Enum.max_by(data, fn {_, v} -> byte_size(JSON.encode!(v)) end)
      error("data is larger than 64 KB: shorten the field \"#{key}\", the largest")
    end
  end

  defp invalid!(%{key: key}, why), do: throw({:invalid, "The field \"#{key}\" #{why}"})

  defp error(message), do: {:error, DomainError.new(:invalid_input, message)}
end
