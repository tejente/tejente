defmodule Tejente.Knowledge.Exports.Domain.VaultRefs do
  @moduledoc """
  The contents of the vault a line of a package refers to (EX6). A content is referred to by a `vault_ref`
  (or `vault`) field of a stored object, wherever it is nested (`Codec` writes the atom keys of an object
  under `"$am"` or `"f"`), or by the stream of the events of a file kept with no document. What somebody else
  wrote (a text, the fields of a form) is never a field of such an object, so it cannot name a content.
  """
  @ref ~r/\Avault_[0-9a-f]{64}\z/

  @spec of(String.t(), map()) :: [String.t()]
  def of(collection, line) do
    Enum.uniq(stream(collection, line) ++ walk(line, []))
  end

  defp stream("knowledge.events", %{"stream" => "vault:" <> ref}), do: only(ref)
  defp stream(_collection, _line), do: []

  defp walk(%{} = map, acc) do
    acc = map |> object() |> acc_refs(acc)
    Enum.reduce(map, acc, fn {_, value}, acc -> walk(value, acc) end)
  end

  defp walk(list, acc) when is_list(list), do: Enum.reduce(list, acc, &walk/2)
  defp walk(_value, acc), do: acc

  defp object(%{"$am" => %{} = fields}), do: fields
  defp object(%{"f" => %{} = fields}), do: fields
  defp object(_), do: %{}

  defp acc_refs(fields, acc),
    do: only(fields["vault_ref"]) ++ only(fields["vault"]) ++ acc

  defp only(ref) when is_binary(ref), do: if(Regex.match?(@ref, ref), do: [ref], else: [])
  defp only(_), do: []
end
