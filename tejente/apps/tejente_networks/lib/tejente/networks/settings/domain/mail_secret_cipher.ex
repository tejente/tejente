defmodule Tejente.Networks.Settings.Domain.MailSecretCipher do
  @moduledoc "Port that keeps the secret of a network's mail unreadable at rest, tied to its network."

  @callback encrypt(network_id :: String.t(), plain :: String.t()) :: binary()
  @doc "`:error` when it cannot be read: another network, altered, or the key of the server changed."
  @callback decrypt(network_id :: String.t(), binary()) :: {:ok, String.t()} | :error
end
