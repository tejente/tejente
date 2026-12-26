defmodule Tejente.Knowledge.Secrets.Application.ListSecrets do
  @moduledoc "OS9: the sender's secrets, newest first, with their state and nothing that reads them."
  alias Tejente.Knowledge.Secrets.Domain.Secret
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t()) :: {:ok, [map()]} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id) do
    Context.run(fn ->
      actor = Context.resolve!(d, actor_id)
      now = Context.now(d)

      for secret <- d.secrets.list(d.scope, actor.id) do
        secret
        |> Map.take([:id, :subject, :recipient_email, :created_at, :expires_at, :closed_at])
        |> Map.put(:state, Secret.state(secret, now))
      end
    end)
  end
end
