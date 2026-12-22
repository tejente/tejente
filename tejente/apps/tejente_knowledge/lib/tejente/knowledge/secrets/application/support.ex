defmodule Tejente.Knowledge.Secrets.Application.Support do
  @moduledoc "What the use cases of one-time secrets share: the lock, the dead link and the audit line."
  alias Tejente.Knowledge.Secrets.Domain.Secret
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.{DomainError, Tx}

  # One writer of secrets per network at a time: the limits are counted and written without races.
  @lock "_secrets"

  @doc "Runs `fun` in the unit of work of the secrets of the network."
  def transaction(%Deps{} = d, fun), do: d.uow.in_area(d.scope, @lock, fun)

  @doc """
  The answer to a link that gives nothing: used, expired, cancelled, unknown, of somebody who left or of a
  network that does not accept writes. One error, so nobody can tell them apart (OS5).
  """
  def gone, do: DomainError.new(:gone, "Gone")

  @doc "The secret of a token that can be collected now, or raises `gone/0`."
  @spec live!(Deps.t(), Tx.reader(), term()) :: Secret.t()
  def live!(%Deps{} = d, reader, token) do
    with true <- is_binary(token) and token != "",
         true <- Context.writable?(d),
         %Secret{} = secret <-
           d.secrets.find(reader, Secret.hash_token(token), Context.now(d)),
         %{} <- Context.resolve(d, secret.owner) do
      secret
    else
      _ -> raise gone()
    end
  end

  @doc "Writes a line of the audit: `actor` is nil for whoever holds the link."
  @spec log(Deps.t(), Tx.t(), Secret.t(), atom(), String.t() | nil) :: :ok
  def log(%Deps{} = d, tx, %Secret{} = secret, action, actor \\ nil) do
    d.secrets.log(tx, %{
      id: Context.next_id(d, "secretaudit"),
      secret_id: secret.id,
      owner: secret.owner,
      action: action,
      actor: actor,
      channel: secret.channel,
      recipient_email: secret.recipient_email,
      subject: secret.subject,
      at: Context.now(d)
    })
  end
end
