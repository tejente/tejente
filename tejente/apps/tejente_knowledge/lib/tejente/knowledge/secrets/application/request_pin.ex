defmodule Tejente.Knowledge.Secrets.Application.RequestPin do
  @moduledoc """
  OS7, OS8: a new PIN for the address the sender named. `input`: `token` and `ip`. Returns
  `%{delivery: %{to, pin, expires_at, owner, owner_user_id}}`: the web sends the mail after this returned
  and never puts the PIN anywhere else.

  Limits, so that asking again never gives unlimited attempts: 3 PINs per address and hour, 10 per IP and
  hour, and 10 per secret in its whole life (with 5 attempts each, 50 guesses out of a million).
  """
  alias Tejente.Knowledge.Secrets.Application.Support
  alias Tejente.Knowledge.Secrets.Domain.Secret
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Shared.SixDigitCode

  @per_email 3
  @per_ip 10
  @per_secret 10
  @window_seconds 3600

  @spec run(Deps.t(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, input) do
    Context.run(fn ->
      # a dead link costs no hashing
      _ = Support.live!(d, d.scope, input[:token])
      code = SixDigitCode.generate()
      ip_hash = SixDigitCode.ip_hash("secret", input[:ip])

      Support.transaction(d, &deliver(d, &1, input[:token], code, ip_hash))
    end)
  end

  defp deliver(d, tx, token, code, ip_hash) do
    secret = Support.live!(d, tx, token)

    if not Secret.pin_required?(secret),
      do: Context.fail!(:invalid_input, "That secret has no PIN")

    within_limits!(d, tx, secret, ip_hash)
    %{delivery: create(d, tx, secret, code, ip_hash)}
  end

  defp within_limits!(d, tx, secret, ip_hash) do
    since = DateTime.add(Context.now(d), -@window_seconds, :second)
    count = &d.secrets.count_pins(tx, &1, &2, &3)

    if count.(:secret, secret.id, secret.created_at) >= @per_secret or
         count.(:email, secret.recipient_email, since) >= @per_email or
         (ip_hash != nil and count.(:ip, ip_hash, since) >= @per_ip),
       do: Context.fail!(:rate_limited, "Too many PINs asked for")
  end

  defp create(d, tx, secret, {pin, salt, hash}, ip_hash) do
    now = Context.now(d)
    expires_at = DateTime.add(now, SixDigitCode.ttl_seconds(), :second)

    :ok =
      d.secrets.add_pin(tx, %{
        id: Context.next_id(d, "secretpin"),
        secret_id: secret.id,
        email: secret.recipient_email,
        ip_hash: ip_hash,
        salt: salt,
        pin_hash: hash,
        expires_at: expires_at,
        inserted_at: now
      })

    %{
      to: secret.recipient_email,
      pin: pin,
      expires_at: expires_at,
      owner: secret.owner,
      owner_user_id: secret.owner_user_id
    }
  end
end
