defmodule Tejente.Knowledge.ExternalSystems.Domain.Message do
  @moduledoc "One thing to send to a system: signed with `secret` under `id`, dated `at`."

  @derive {Inspect, only: [:id, :at]}
  @enforce_keys [:url, :secret, :id, :at, :body]
  defstruct [:url, :secret, :id, :at, :body]

  @type t :: %__MODULE__{
          url: String.t(),
          secret: String.t(),
          id: String.t(),
          at: DateTime.t(),
          body: binary()
        }
end
