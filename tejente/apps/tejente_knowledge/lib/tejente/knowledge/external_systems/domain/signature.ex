defmodule Tejente.Knowledge.ExternalSystems.Domain.Signature do
  @moduledoc """
  The signature of what is sent to a system, in the format of Standard Webhooks: the headers `webhook-id`,
  `webhook-timestamp` (seconds since 1970) and `webhook-signature` (`v1,` and the base64 of the HMAC-SHA256 of
  `id.timestamp.body` under the bytes of the secret). `docs/EXTERNAL_SYSTEMS.md` explains how to check it.
  """

  @prefix "whsec_"
  @bytes 32

  @doc "A new signing secret."
  @spec new_secret() :: String.t()
  def new_secret, do: @prefix <> Base.encode64(:crypto.strong_rand_bytes(@bytes))

  @spec headers(String.t(), String.t(), integer(), binary()) :: [{String.t(), String.t()}]
  def headers(secret, id, timestamp, body) do
    [
      {"webhook-id", id},
      {"webhook-timestamp", Integer.to_string(timestamp)},
      {"webhook-signature", sign(secret, id, timestamp, body)}
    ]
  end

  @spec sign(String.t(), String.t(), integer(), binary()) :: String.t()
  def sign(@prefix <> encoded, id, timestamp, body) do
    key = Base.decode64!(encoded)
    "v1," <> Base.encode64(:crypto.mac(:hmac, :sha256, key, "#{id}.#{timestamp}.#{body}"))
  end
end
