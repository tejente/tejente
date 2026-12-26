defmodule Tejente.Knowledge.Secrets.Application.RequestPin do
  @moduledoc """
  OS7, OS8: a new PIN for the address the sender named. `input`: `token` and `ip`. Returns
  `%{delivery: %{to, pin, expires_at, owner, owner_user_id}}`: the web sends the mail after this returned
  and never puts the PIN anywhere else.

  Limits, so that asking again never gives unlimited attempts: 3 PINs per address and hour, 10 per IP and
  hour, and 10 per secret in its whole life (with 5 attempts each, 50 guesses out of a million).
  """
  alias Tejente.Knowledge.Secrets.Application.{Pins, Support}
  alias Tejente.Knowledge.Secrets.Domain.Secret
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, input) do
    Context.run(fn ->
      # a dead link costs no hashing
      _ = Support.live!(d, d.scope, input[:token])
      new = Pins.new(input[:ip])

      Support.transaction(d, &issue!(d, &1, input, new))
    end)
  end

  defp issue!(d, tx, input, new) do
    secret = Support.live!(d, tx, input[:token])

    if not Secret.pin_required?(secret),
      do: Context.fail!(:invalid_input, "That secret has no PIN")

    %{delivery: Pins.issue!(d, tx, secret, new)}
  end
end
