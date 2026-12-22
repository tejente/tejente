defmodule Tejente.Knowledge.Secrets.Application.Paste do
  @moduledoc """
  OS23-OS25: stores the text somebody pastes, once, sealed. `input`: `token`, `pin` when the requester named
  an address, and `content`, a function that returns the text: so the text is in no argument a crash report or
  a log could print. Returns `%{secret_id, owner, owner_user_id}`.

  A wrong or missing PIN, a text that does not fit and a server without a key store nothing and leave the
  request as it was.
  """
  alias Tejente.Knowledge.Secrets.Application.{Pins, Support}
  alias Tejente.Knowledge.Secrets.Domain.SecretRequest
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, input) do
    # the failed attempt and its line of audit must be committed: the refusal is a value, not a raise
    case Context.run(fn -> paste(d, input) end) do
      {:ok, {:ok, pasted}} -> {:ok, pasted}
      {:ok, :invalid_pin} -> {:error, DomainError.new(:invalid_pin, "The PIN is not valid")}
      error -> error
    end
  end

  defp paste(d, input) do
    _ = Support.request!(d, d.scope, input[:token])
    text = Context.ok!(SecretRequest.text(input.content.()))
    :ok = Support.cipher!(d)

    Support.transaction(d, fn tx ->
      request = Support.request!(d, tx, input[:token])

      case check_pin(d, tx, request, input[:pin]) do
        :ok -> store(d, tx, request, text)
        :invalid_pin -> :invalid_pin
      end
    end)
  end

  defp check_pin(_d, _tx, %{pin_required: false}, _given), do: :ok

  defp check_pin(d, tx, request, given) do
    case Pins.check(d, tx, request.id, given) do
      :ok ->
        :ok

      :wrong ->
        :ok = Support.log(d, tx, request, :pin_failed, nil, %{channel: "web"})
        :invalid_pin

      :none ->
        :invalid_pin
    end
  end

  defp store(d, tx, request, text) do
    with {:ok, sealed} <- d.secret_cipher.seal(d.scope, request.id, text),
         :ok <- d.secret_requests.paste(tx, request.id, sealed, Context.now(d)) do
      :ok =
        Support.log(d, tx, request, :pasted, nil, %{
          channel: "web",
          depositor_email: request.recipient_email,
          depositor_verified: request.pin_required
        })

      {:ok, %{secret_id: request.id, owner: request.owner, owner_user_id: request.owner_user_id}}
    else
      {:error, :no_key} -> Support.unavailable!()
      :gone -> raise Support.gone()
    end
  end
end
