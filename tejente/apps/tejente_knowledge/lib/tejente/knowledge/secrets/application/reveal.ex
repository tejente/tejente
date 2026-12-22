defmodule Tejente.Knowledge.Secrets.Application.Reveal do
  @moduledoc """
  OS5-OS7: hands over the content, once, and deletes it. `input`: `token` and, when the secret was sent to an
  address, `pin`. Returns `%{ciphertext, iv}`. Without the right PIN the content is never read: `:invalid_pin`
  whether it is wrong, expired, out of attempts or was never asked for. Each try takes one of the 5 attempts
  before the PIN is looked at.
  """
  alias Tejente.Knowledge.Secrets.Application.Support
  alias Tejente.Knowledge.Secrets.Domain.Secret
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError
  alias Tejente.Shared.SixDigitCode

  @spec run(Deps.t(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, input) do
    # the failed attempt and its line of audit must be committed: the refusal is a value, not a raise
    case Context.run(fn -> reveal(d, input) end) do
      {:ok, {:ok, content}} -> {:ok, content}
      {:ok, :invalid_pin} -> {:error, DomainError.new(:invalid_pin, "The PIN is not valid")}
      error -> error
    end
  end

  defp reveal(d, input) do
    _ = Support.live!(d, d.scope, input[:token])

    Support.transaction(d, fn tx ->
      secret = Support.live!(d, tx, input[:token])

      case check_pin(d, tx, secret, input[:pin]) do
        :ok -> take(d, tx, secret)
        :invalid_pin -> :invalid_pin
      end
    end)
  end

  defp take(d, tx, secret) do
    case d.secrets.take(tx, secret.id, Context.now(d)) do
      {:ok, content} ->
        :ok = Support.log(d, tx, secret, :collected)
        {:ok, content}

      :gone ->
        raise Support.gone()
    end
  end

  defp check_pin(d, tx, secret, given) do
    if Secret.pin_required?(secret),
      do: claim_pin(d, tx, secret, given),
      else: :ok
  end

  defp claim_pin(d, tx, secret, given) do
    now = Context.now(d)

    case d.secrets.claim_attempt(tx, secret.id, now, SixDigitCode.max_attempts()) do
      {:ok, pin} ->
        if SixDigitCode.valid?(given, pin.salt, pin.pin_hash) do
          d.secrets.use_pin(tx, pin.id, now)
        else
          :ok = Support.log(d, tx, secret, :pin_failed)
          :invalid_pin
        end

      :error ->
        :invalid_pin
    end
  end
end
