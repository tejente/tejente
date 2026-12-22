defmodule Tejente.Knowledge.Secrets.Application.RequestSecret do
  @moduledoc """
  OS21: asks somebody for a secret. `cmd`: `subject`, `ttl_seconds`, `recipient_email` (of who is asked),
  `mail?` (whether the installation sends mail) and `owner_user_id`. Returns `%{secret_id, token,
  expires_at}`: the only time the paste token exists on the server. Refused without a vault key (OS25).
  """
  alias Tejente.Knowledge.Secrets.Application.Support
  alias Tejente.Knowledge.Secrets.Domain.{Secret, SecretRequest}
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd) do
    Context.run(fn ->
      actor = Context.resolve!(d, actor_id)
      :ok = Context.writable!(d)
      :ok = Support.cipher!(d)
      content = Context.ok!(SecretRequest.content(cmd))
      {token, token_hash} = Secret.new_token()
      now = Context.now(d)

      request = %SecretRequest{
        id: Context.next_id(d, "secretreq"),
        owner: actor.id,
        owner_user_id: cmd.owner_user_id,
        channel: Support.channel(d),
        subject: content.subject,
        recipient_email: content.recipient_email,
        pin_required: content.pin_required,
        token_hash: token_hash,
        created_at: now,
        expires_at: DateTime.add(now, content.ttl_seconds, :second)
      }

      Support.transaction(d, fn tx ->
        :ok = d.secret_requests.insert(tx, request)
        :ok = Support.log(d, tx, request, :requested, actor.id)
      end)

      %{secret_id: request.id, token: token, expires_at: request.expires_at}
    end)
  end
end
