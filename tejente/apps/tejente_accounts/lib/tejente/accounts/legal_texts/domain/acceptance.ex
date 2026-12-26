defmodule Tejente.Accounts.LegalTexts.Domain.Acceptance do
  @moduledoc """
  LT11: what one account accepted, and when: the number of the publication (nil while the default text was in
  force), a hash of the two texts it was shown, which also tells which default text it was, and the language. It
  is only added, never changed; it goes when the account is deleted.
  """
  @enforce_keys [:user_id, :number, :hash, :locale, :accepted_at]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          user_id: String.t(),
          number: pos_integer() | nil,
          hash: String.t(),
          locale: String.t(),
          accepted_at: DateTime.t()
        }

  @typedoc "What a person was shown, as the server worked it out."
  @type shown :: %{number: pos_integer() | nil, hash: String.t(), locale: String.t()}

  @spec new(String.t(), shown(), DateTime.t()) :: t()
  def new(user_id, %{number: number, hash: hash, locale: locale}, accepted_at) do
    %__MODULE__{
      user_id: user_id,
      number: number,
      hash: hash,
      locale: locale,
      accepted_at: accepted_at
    }
  end
end
