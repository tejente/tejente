defmodule Tejente.Accounts.Users.Infrastructure.WordPasswordGenerator do
  @moduledoc """
  AUTH14: four words of a list of 1,024 and three digits, joined by hyphens (`tilo-marea-cobre-faro-427`):
  about 50 bits, easy to read aloud and to type, and always a valid password (12 to 72 bytes). Every choice
  is made with the system's strong random source, never with `:rand`.
  """
  @behaviour Tejente.Accounts.Users.Domain.PasswordGenerator

  @external_resource Path.expand("../../../../../priv/wordlist/es_1024.txt", __DIR__)

  @words @external_resource
         |> File.read!()
         |> String.split("\n", trim: true)
         |> List.to_tuple()

  # 1,024 is a power of two: two random bytes reduced modulo 1,024 are exactly uniform.
  @size 1024
  if tuple_size(@words) != @size, do: raise("the word list must have exactly #{@size} words")

  @doc "The list the words come from."
  @spec words() :: [String.t()]
  def words, do: Tuple.to_list(@words)

  @impl true
  def generate do
    words = for _ <- 1..4, do: elem(@words, random(2, @size))
    # four random bytes modulo 1,000: the bias is about one in ten million
    digits = random(4, 1000) |> Integer.to_string() |> String.pad_leading(3, "0")

    Enum.join(words ++ [digits], "-")
  end

  defp random(bytes, modulus),
    do: bytes |> :crypto.strong_rand_bytes() |> :binary.decode_unsigned() |> rem(modulus)
end
