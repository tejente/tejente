defmodule Tejente.Knowledge.Secrets.Application.ListRequests do
  @moduledoc """
  OS27: what a person has asked for, newest first, with its state and nothing that reads or writes it.
  `cmd`: `owner_user_id`.
  """
  alias Tejente.Knowledge.Secrets.Domain.SecretRequest
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map()) :: {:ok, [map()]} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, %{owner_user_id: user_id}) do
    Context.run(fn ->
      actor = Context.resolve!(d, actor_id)
      now = Context.now(d)

      for request <- d.secret_requests.list(d.scope, actor.id, user_id) do
        request
        |> Map.take([:id, :subject, :recipient_email, :channel, :created_at, :expires_at])
        |> Map.put(:state, SecretRequest.state(request, now))
      end
    end)
  end
end
