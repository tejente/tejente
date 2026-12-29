defmodule Tejente.Knowledge.ExternalSystems.Infrastructure.Sealed do
  @moduledoc """
  The address and the signing secret of a system at rest: AES-256-GCM with a random IV under
  `config :tejente_knowledge, :event_secret_key`, the network, the system and which of its two values as
  additional data. What cannot be opened reads as no address and no secret.
  """

  @spec seal(String.t(), %{url: String.t() | nil, secret: String.t() | nil}) :: binary()
  def seal(context, %{url: url, secret: secret}) do
    iv = :crypto.strong_rand_bytes(12)
    plain = JSON.encode!(%{url: url, secret: secret})

    {cipher, tag} =
      :crypto.crypto_one_time_aead(:aes_256_gcm, key(), iv, plain, aad(context), true)

    iv <> tag <> cipher
  end

  @spec open(String.t(), binary()) :: %{url: String.t() | nil, secret: String.t() | nil}
  def open(context, <<iv::binary-12, tag::binary-16, cipher::binary>>) do
    case :crypto.crypto_one_time_aead(
           :aes_256_gcm,
           key(),
           iv,
           cipher,
           aad(context),
           tag,
           false
         ) do
      :error ->
        %{url: nil, secret: nil}

      plain ->
        %{"url" => url, "secret" => secret} = JSON.decode!(plain)
        %{url: url, secret: secret}
    end
  end

  defp aad(context), do: "external_system|v1|" <> context

  defp key,
    do: :tejente_knowledge |> Application.fetch_env!(:event_secret_key) |> Base.decode64!()
end
