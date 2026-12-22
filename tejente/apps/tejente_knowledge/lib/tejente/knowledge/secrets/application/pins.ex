defmodule Tejente.Knowledge.Secrets.Application.Pins do
  @moduledoc """
  The PINs of one-time secrets, the same for collecting a sent one and for pasting a requested one (OS7, OS8,
  OS23). Limits, so that asking again never gives unlimited attempts: 3 PINs per address and hour, 10 per IP
  and hour, and 10 per secret in its whole life (with 5 attempts each, 50 guesses out of a million).
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.Tx
  alias Tejente.Shared.SixDigitCode

  @per_email 3
  @per_ip 10
  @per_secret 10
  @window_seconds 3600

  @typedoc "A code before it is kept: its hash is computed outside the lock, as it takes long."
  @type new :: {{String.t(), binary(), binary()}, String.t() | nil}

  @spec new(String.t() | nil) :: new()
  def new(ip), do: {SixDigitCode.generate(), SixDigitCode.ip_hash("secret", ip)}

  @doc "Keeps the new PIN of a secret or request, within the limits, and returns what the mail needs."
  @spec issue!(Deps.t(), Tx.t(), struct(), new()) :: map()
  def issue!(%Deps{} = d, tx, item, {{pin, salt, hash}, ip_hash}) do
    within_limits!(d, tx, item, ip_hash)
    now = Context.now(d)
    expires_at = DateTime.add(now, SixDigitCode.ttl_seconds(), :second)

    :ok =
      d.secrets.add_pin(tx, %{
        id: Context.next_id(d, "secretpin"),
        secret_id: item.id,
        email: item.recipient_email,
        ip_hash: ip_hash,
        salt: salt,
        pin_hash: hash,
        expires_at: expires_at,
        inserted_at: now
      })

    %{
      to: item.recipient_email,
      pin: pin,
      expires_at: expires_at,
      owner: item.owner,
      owner_user_id: item.owner_user_id
    }
  end

  defp within_limits!(d, tx, item, ip_hash) do
    since = DateTime.add(Context.now(d), -@window_seconds, :second)
    count = &d.secrets.count_pins(tx, &1, &2, &3)

    if count.(:secret, item.id, item.created_at) >= @per_secret or
         count.(:email, item.recipient_email, since) >= @per_email or
         (ip_hash != nil and count.(:ip, ip_hash, since) >= @per_ip),
       do: Context.fail!(:rate_limited, "Too many PINs asked for")
  end

  @doc """
  Takes one of the attempts of the live PIN and checks `given` with it: `:wrong` when it does not match,
  `:none` when there is no PIN to try (never asked for, expired or out of attempts).
  """
  @spec check(Deps.t(), Tx.t(), String.t(), term()) :: :ok | :wrong | :none
  def check(%Deps{} = d, tx, secret_id, given) do
    now = Context.now(d)

    case d.secrets.claim_attempt(tx, secret_id, now, SixDigitCode.max_attempts()) do
      {:ok, pin} ->
        if SixDigitCode.valid?(given, pin.salt, pin.pin_hash),
          do: d.secrets.use_pin(tx, pin.id, now),
          else: :wrong

      :error ->
        :none
    end
  end
end
