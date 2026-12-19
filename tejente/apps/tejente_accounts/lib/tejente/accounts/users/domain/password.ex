defmodule Tejente.Accounts.Users.Domain.Password do
  @moduledoc """
  A plain password on its way to the hasher: 12 to 72 bytes, never trimmed,
  never persisted and hidden from `inspect` (logs, crash reports).
  """
  @enforce_keys [:value]
  defstruct [:value]

  @type t :: %__MODULE__{value: String.t()}

  @spec new(term()) :: {:ok, t()} | {:error, Tejente.Shared.ValueObject.error()}
  def new(raw) when is_binary(raw) do
    cond do
      not String.valid?(raw) -> {:error, {:invalid, __MODULE__, :encoding}}
      byte_size(raw) in 12..72 -> {:ok, %__MODULE__{value: raw}}
      true -> {:error, {:invalid, __MODULE__, :password_length}}
    end
  end

  def new(_raw), do: {:error, {:invalid, __MODULE__, :type}}

  @spec value(t()) :: String.t()
  def value(%__MODULE__{value: value}), do: value

  defimpl Inspect do
    def inspect(_password, _opts), do: "#Password<redacted>"
  end
end
