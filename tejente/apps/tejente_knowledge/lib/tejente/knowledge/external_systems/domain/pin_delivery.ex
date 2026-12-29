defmodule Tejente.Knowledge.ExternalSystems.Domain.PinDelivery do
  @moduledoc "What the mail with a PIN needs. The PIN and the address are never printed."

  @derive {Inspect, except: [:to, :pin]}
  defstruct [:to, :pin, :expires_at, :system_name, :host]

  @type t :: %__MODULE__{
          to: String.t(),
          pin: String.t(),
          expires_at: DateTime.t(),
          system_name: String.t(),
          host: String.t() | nil
        }
end
