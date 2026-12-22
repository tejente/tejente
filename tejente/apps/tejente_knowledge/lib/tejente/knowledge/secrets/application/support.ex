defmodule Tejente.Knowledge.Secrets.Application.Support do
  @moduledoc "What the use cases of one-time secrets share: the lock, the dead link, the cipher and the audit line."
  alias Tejente.Knowledge.Secrets.Domain.{Secret, SecretRequest}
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

  @doc "The waiting request of a paste token that can be pasted now, or raises `gone/0`."
  @spec request!(Deps.t(), Tx.reader(), term()) :: SecretRequest.t()
  def request!(%Deps{} = d, reader, token) do
    with true <- is_binary(token) and token != "",
         true <- Context.writable?(d),
         %SecretRequest{} = request <-
           d.secret_requests.find(reader, Secret.hash_token(token), Context.now(d)),
         %{} <- Context.resolve(d, request.owner) do
      request
    else
      _ -> raise gone()
    end
  end

  @doc "Whether an agent's key is what acts, or a person or nobody we know."
  @spec channel(Deps.t()) :: String.t()
  def channel(%Deps{} = d),
    do: if(Map.has_key?(Context.provenance(d), :via), do: "agent", else: "web")

  @doc "Refuses when the installation has no key to keep a requested secret with: never in the clear."
  @spec cipher!(Deps.t()) :: :ok
  def cipher!(%Deps{} = d),
    do: if(d.secret_cipher.available?(d.scope), do: :ok, else: unavailable!())

  @spec unavailable!() :: no_return()
  def unavailable!,
    do:
      Context.fail!(
        :secrets_unavailable,
        "This server has no vault key to keep a requested secret with"
      )

  @doc """
  Writes a line of the audit: `actor` is nil for whoever holds the link. `extra` sets `channel` (by default
  the one the secret was made through) and, in a paste, `depositor_email` and `depositor_verified`.
  """
  @spec log(Deps.t(), Tx.t(), Secret.t() | SecretRequest.t(), atom(), String.t() | nil, map()) ::
          :ok
  def log(%Deps{} = d, tx, %kind{} = item, action, actor \\ nil, extra \\ %{})
      when kind in [Secret, SecretRequest] do
    d.secrets.log(tx, %{
      id: Context.next_id(d, "secretaudit"),
      secret_id: item.id,
      owner: item.owner,
      kind: if(kind == Secret, do: :send, else: :request),
      action: action,
      actor: actor,
      channel: Map.get(extra, :channel, item.channel),
      recipient_email: item.recipient_email,
      subject: item.subject,
      depositor_email: extra[:depositor_email],
      depositor_verified: extra[:depositor_verified],
      at: Context.now(d)
    })
  end
end
