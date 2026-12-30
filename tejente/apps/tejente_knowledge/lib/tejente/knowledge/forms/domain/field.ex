defmodule Tejente.Knowledge.Forms.Domain.Field do
  @moduledoc """
  One field of a form (FM1): a key, a label, a type, a help text and whether it is required; `option` takes
  its values from a closed list. A form has from 1 to 30. Pure.
  """
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @enforce_keys [:key, :label, :type]
  defstruct [:key, :label, :type, :help, :options, required: false]

  @type t :: %__MODULE__{}

  @types ~w(short_text long_text number date yes_no option email phone)a
  @max_fields 30
  @max_options 50

  def types, do: @types

  @doc "The fields as structs, or the first thing wrong with them."
  @spec validate(term()) :: {:ok, [t()]} | {:error, DomainError.t()}
  def validate(raw) when is_list(raw) and raw != [] and length(raw) <= @max_fields do
    fields = Enum.map(raw, &field!/1)

    case fields -- Enum.uniq_by(fields, & &1.key) do
      [] -> {:ok, fields}
      [twice | _] -> error("fields: the key \"#{twice.key}\" is used twice")
    end
  catch
    {:invalid, message} -> error(message)
  end

  def validate(_raw), do: error("A form has from 1 to #{@max_fields} fields")

  defp field!(%{} = raw) do
    key = raw[:key]

    if not (is_binary(key) and Regex.match?(~r/\A[a-z][a-z0-9_]{0,39}\z/, key)),
      do:
        invalid!(
          "fields: a key is up to 40 lowercase letters, digits and _, starting with a letter"
        )

    type = type!(raw[:type], key)

    %__MODULE__{
      key: key,
      type: type,
      label: text!(raw[:label], 200, "label", key) || invalid!("field \"#{key}\" needs a label"),
      help: text!(raw[:help], 500, "help", key),
      required: raw[:required] == true,
      options: options!(type, raw[:options], key)
    }
  end

  defp field!(_raw), do: invalid!("fields: each field is an object")

  defp type!(type, key) do
    Enum.find(@types, &(&1 == type or Atom.to_string(&1) == type)) ||
      invalid!("field \"#{key}\": type is one of #{Enum.join(@types, ", ")}")
  end

  defp text!(nil, _max, _name, _key), do: nil

  defp text!(value, max, name, key) when is_binary(value) do
    value = String.trim(value)

    cond do
      String.length(value) > max ->
        invalid!("field \"#{key}\": #{name} has at most #{max} characters")

      String.contains?(value, <<0>>) ->
        invalid!("field \"#{key}\": #{name} has a character that cannot be stored")

      value == "" ->
        nil

      true ->
        value
    end
  end

  defp text!(_value, _max, name, key), do: invalid!("field \"#{key}\": #{name} is a text")

  defp options!(:option, options, key)
       when is_list(options) and options != [] and length(options) <= @max_options do
    options =
      Enum.map(options, fn option ->
        text!(option, 200, "option", key) || invalid!("field \"#{key}\": an option is empty")
      end)

    if options != Enum.uniq(options), do: invalid!("field \"#{key}\": an option is repeated")
    options
  end

  defp options!(:option, _options, key),
    do: invalid!("field \"#{key}\": option needs from 1 to #{@max_options} options")

  defp options!(_type, options, _key) when options in [nil, []], do: nil
  defp options!(_type, _options, key), do: invalid!("field \"#{key}\": only option takes options")

  defp invalid!(message), do: throw({:invalid, message})

  defp error(message), do: {:error, DomainError.new(:invalid_input, message)}
end
