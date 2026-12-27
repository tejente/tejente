defmodule Tejente.Networks.Settings.Domain.AiCredit do
  @moduledoc """
  AIK7: the AI credit of a network: how much, in USD, it may spend with the key of the instance, and since when
  its spending counts. At most one per network, and a network with a key of its own does not use it meanwhile.
  """
  @enforce_keys [:network_id, :credit_usd, :granted_at]
  defstruct [:network_id, :credit_usd, :granted_at]

  @type t :: %__MODULE__{
          network_id: String.t(),
          credit_usd: Decimal.t(),
          granted_at: DateTime.t()
        }
end
