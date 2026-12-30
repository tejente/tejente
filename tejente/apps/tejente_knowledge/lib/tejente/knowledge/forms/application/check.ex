defmodule Tejente.Knowledge.Forms.Application.Check do
  @moduledoc """
  Which fields of a submission are wrong (FM27), so that a page says it beside each one: the same rules
  `submit` applies (FM2, FM3), one field at a time. Pure: it reads and stores nothing.

  `fields`: as a use case of forms gives them. `data`: JSON values by field key.
  """
  alias Tejente.Knowledge.Forms.Domain.Values

  @spec run([map()], map()) :: %{String.t() => :required | :invalid}
  def run(fields, data) do
    for field <- fields,
        given = Map.take(data, [field.key]),
        match?({:error, _}, Values.check([field], given)),
        into: %{} do
      {field.key, if(field.required and blank?(given[field.key]), do: :required, else: :invalid)}
    end
  end

  defp blank?(nil), do: true
  defp blank?(value) when is_binary(value), do: String.trim(value) == ""
  defp blank?(_value), do: false
end
