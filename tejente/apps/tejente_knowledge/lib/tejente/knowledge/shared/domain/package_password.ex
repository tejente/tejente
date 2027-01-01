defmodule Tejente.Knowledge.Shared.Domain.PackagePassword do
  @moduledoc """
  The password of a protected export (NX19): any text, compared in its composed Unicode form (NFC), so that the
  same one typed on another keyboard opens the file. A new one has a minimum of characters; one typed to open a
  file has only the maximum, which is there so that nobody pays for deriving a key from megabytes. Pure.
  """
  @min 12
  @max 256
  @max_bytes 1_024

  def min_length, do: @min
  def max_length, do: @max

  @doc "A password chosen for a new file."
  @spec new(term()) :: {:ok, String.t()} | {:error, :too_short | :too_long | :invalid}
  def new(value) do
    with {:ok, password} <- typed(value) do
      if String.length(password) < @min, do: {:error, :too_short}, else: {:ok, password}
    end
  end

  @doc "A password given to open a file."
  @spec typed(term()) :: {:ok, String.t()} | {:error, :too_long | :invalid}
  def typed(value) when is_binary(value) and byte_size(value) <= @max_bytes do
    case :unicode.characters_to_nfc_binary(value) do
      password when is_binary(password) ->
        if String.length(password) > @max, do: {:error, :too_long}, else: {:ok, password}

      _ ->
        {:error, :invalid}
    end
  end

  def typed(value) when is_binary(value), do: {:error, :too_long}
  def typed(_), do: {:error, :invalid}
end
