defmodule Tejente.Knowledge.Shared.Domain.Words do
  @moduledoc "How words are compared when someone types them: lower case, no accents, no punctuation."

  @spec normalize(String.t() | nil) :: String.t()
  def normalize(text) do
    text
    |> to_string()
    |> String.downcase()
    |> :unicode.characters_to_nfd_binary()
    |> String.replace(~r/\p{Mn}/u, "")
    |> String.replace(~r/[^[:alnum:]]+/u, " ")
  end

  @spec split(String.t() | nil) :: [String.t()]
  def split(text), do: text |> normalize() |> String.split(" ", trim: true)
end
