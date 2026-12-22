defmodule Tejente.Knowledge.Secrets.Application.Cancel do
  @moduledoc """
  OS9, OS27: who sent a secret destroys it before it is collected, and who asked for one destroys the request,
  pasted or not, before reading it. `cmd`: `secret_id` and, for a request, `owner_user_id`.

  An agent's key cancels what it could have made: a sent one or a request still waiting. What a person has
  already pasted is destroyed only from the web.
  """
  alias Tejente.Knowledge.Secrets.Application.Support
  alias Tejente.Knowledge.Secrets.Domain.{Secret, SecretRequest}
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, %{secret_id: id} = cmd) do
    Context.run(fn ->
      actor = Context.resolve!(d, actor_id)
      :ok = Context.writable!(d)

      Support.transaction(d, fn tx -> cancel(d, tx, actor, id, cmd[:owner_user_id]) end)
    end)
  end

  defp cancel(d, tx, actor, id, user_id) do
    case d.secrets.get(tx, id) do
      %Secret{owner: owner} = secret when owner == actor.id ->
        close(d, tx, actor, d.secrets, secret)

      _ ->
        cancel_request(d, tx, actor, id, user_id)
    end
  end

  defp cancel_request(d, tx, actor, id, user_id) do
    case d.secret_requests.get(tx, id) do
      %SecretRequest{owner: owner, owner_user_id: ^user_id} = request when owner == actor.id ->
        if request.state == :pasted and Support.channel(d) == "agent",
          do:
            Context.fail!(
              :forbidden,
              "Somebody already pasted it: only the requester cancels it, on the web"
            )

        close(d, tx, actor, d.secret_requests, request)

      _ ->
        Context.fail!(:not_found, "Secret not found")
    end
  end

  defp close(d, tx, actor, store, item) do
    case store.close(tx, item.id, :cancelled, Context.now(d)) do
      :ok ->
        :ok = Support.log(d, tx, item, :cancelled, actor.id, %{channel: Support.channel(d)})
        %{secret_id: item.id}

      :gone ->
        Context.fail!(:invalid_transition, "That secret is no longer pending")
    end
  end
end
