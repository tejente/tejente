defmodule Tejente.Networks.Settings.Domain.AiKey do
  @moduledoc """
  The OpenRouter key a network pays its AI with instead of the one of the instance (AIK1). Pure: `secret` is only
  ever held here already encrypted; of the key itself only its last four characters stay readable, so that an
  administrator knows which one it is.
  """

  # printable, with no space: it travels in a header
  @valid ~r/\A[\x21-\x7e]{16,512}\z/

  @type t :: %__MODULE__{
          network_id: String.t(),
          secret: binary(),
          last4: String.t(),
          failed_at: DateTime.t() | nil,
          failure: String.t() | nil,
          updated_at: DateTime.t() | nil
        }

  @derive {Inspect, except: [:secret]}
  defstruct [:network_id, :secret, :last4, :failed_at, :failure, :updated_at]

  @doc "The key somebody wrote, without the spaces around it; `:error` when it cannot be one."
  @spec parse(term()) :: {:ok, String.t()} | :error
  def parse(plain) when is_binary(plain) do
    plain = String.trim(plain)
    if Regex.match?(@valid, plain), do: {:ok, plain}, else: :error
  end

  def parse(_other), do: :error

  @doc "The row to keep: `plain` only gives its last characters."
  @spec new(String.t(), String.t(), binary(), DateTime.t()) :: t()
  def new(network_id, plain, encrypted, now) do
    %__MODULE__{
      network_id: network_id,
      secret: encrypted,
      last4: String.slice(plain, -4, 4),
      updated_at: now
    }
  end
end
