defmodule Tejente.Knowledge.ExternalSystems.Infrastructure.PhaseSigner do
  @moduledoc """
  HMAC-SHA256 with a key derived from `config :tejente_knowledge, :event_secret_key` for this use only: what
  it signs is worth nothing elsewhere, and nothing that key seals or signs elsewhere is worth a code.
  """
  @behaviour Tejente.Knowledge.ExternalSystems.Domain.PhaseSigner

  @purpose "external_phase_code|v1"

  @impl true
  def mac(material), do: hmac(key(), material)

  defp key do
    :tejente_knowledge
    |> Application.fetch_env!(:event_secret_key)
    |> Base.decode64!()
    |> hmac(@purpose)
  end

  defp hmac(key, data), do: :crypto.mac(:hmac, :sha256, key, data)
end
