defmodule Tejente.Knowledge.Secrets.Application.Create do
  @moduledoc """
  OS1-OS3: keeps a text the sender's browser already encrypted. `cmd`: `subject`, `ciphertext`, `iv`,
  `ttl_seconds`, `mail?` (whether the installation sends mail), `recipient_email` and `owner_user_id`.
  Returns `%{secret_id, token, expires_at}`: the only time the token exists on the server.
  """
  alias Tejente.Knowledge.Secrets.Application.Support
  alias Tejente.Knowledge.Secrets.Domain.Secret
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd) do
    Context.run(fn ->
      actor = Context.resolve!(d, actor_id)
      :ok = Context.writable!(d)
      content = Context.ok!(Secret.content(cmd))
      {token, token_hash} = Secret.new_token()
      now = Context.now(d)

      secret = %Secret{
        id: Context.next_id(d, "secret"),
        owner: actor.id,
        owner_user_id: cmd.owner_user_id,
        channel: "web",
        subject: content.subject,
        recipient_email: content.recipient_email,
        token_hash: token_hash,
        ciphertext: content.ciphertext,
        iv: content.iv,
        created_at: now,
        expires_at: DateTime.add(now, content.ttl_seconds, :second)
      }

      Support.transaction(d, fn tx ->
        :ok = d.secrets.insert(tx, secret)
        :ok = Support.log(d, tx, secret, :created, actor.id)
      end)

      %{secret_id: secret.id, token: token, expires_at: secret.expires_at}
    end)
  end
end
