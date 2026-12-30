defmodule Tejente.Knowledge.Forms.Domain.CaseCode do
  @moduledoc "The code of the name of a case that a submission opened (FM41): 6 characters, not in sequence."

  # without 0, O, 1, I, L and U, which are taken for one another
  @alphabet ~c"23456789ABCDEFGHJKMNPQRSTVWXYZ"
  @length 6

  def random do
    size = length(@alphabet)
    for _ <- 1..@length, into: "", do: <<Enum.at(@alphabet, unbiased(size))>>
  end

  # a byte past the last whole turn of the alphabet is thrown away
  defp unbiased(size) do
    <<byte>> = :crypto.strong_rand_bytes(1)
    if byte < div(256, size) * size, do: rem(byte, size), else: unbiased(size)
  end
end
