defmodule Tejente.Knowledge.Forms.Domain.FormVersion do
  @moduledoc """
  A version of a form (FM6): its name, description, fields, privacy text and destination (FM35). A `draft` is edited in place;
  once `published` it never changes, and each submission keeps the number it came with. Pure.
  """
  alias Tejente.Knowledge.Forms.Domain.{Destination, Field}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @enforce_keys [:form_id, :number, :area, :author, :created_at]
  defstruct [
    :form_id,
    :number,
    :area,
    :name,
    :description,
    :privacy,
    :author,
    :created_at,
    :published_by,
    :published_at,
    :destination,
    fields: [],
    state: :draft
  ]

  @type t :: %__MODULE__{}

  @texts [name: 200, description: 2000, privacy: 5000]

  @doc """
  A draft with `attrs` (`form_id`, `number`, `area`, `by`, `at`) and the content of `changes` over that of
  `base` (a map or a version): what `changes` does not name is kept.
  """
  @spec draft(map(), map(), map()) :: {:ok, t()} | {:error, DomainError.t()}
  def draft(attrs, base, changes) do
    texts =
      for {key, max} <- @texts, into: %{} do
        {key, text!(Map.get(changes, key, Map.get(base, key)), key, max)}
      end

    if is_nil(texts.name), do: throw({:invalid, "A form needs a name"})

    with {:ok, fields} <- fields(changes[:fields], Map.get(base, :fields)),
         {:ok, destination} <- destination(base, changes, fields) do
      {:ok,
       struct!(
         __MODULE__,
         Map.merge(texts, %{
           form_id: attrs.form_id,
           number: attrs.number,
           area: attrs.area,
           author: attrs.by,
           created_at: attrs.at,
           fields: fields,
           destination: destination
         })
       )}
    end
  catch
    {:invalid, message} -> {:error, DomainError.new(:invalid_input, message)}
  end

  def publish(%__MODULE__{} = v, by, at),
    do: %{v | state: :published, published_by: by, published_at: at}

  # what `changes` does not name is kept, and checked again over the fields that are left
  defp destination(base, changes, fields) do
    raw = Map.get(changes, :destination, Map.get(base, :destination))
    Destination.validate(raw, fields)
  end

  defp fields(nil, [_ | _] = kept), do: {:ok, kept}
  defp fields(raw, _kept), do: Field.validate(raw)

  defp text!(nil, _key, _max), do: nil

  defp text!(value, key, max) do
    value = String.trim(value)

    cond do
      String.length(value) > max -> throw({:invalid, "#{key} has at most #{max} characters"})
      value == "" -> nil
      true -> String.replace(value, <<0>>, "")
    end
  end
end
