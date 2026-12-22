defmodule Tejente.Knowledge.Secrets.Application.Cancel do
  @moduledoc "OS9: the sender destroys a secret nobody has collected yet. `cmd`: `secret_id`."
  alias Tejente.Knowledge.Secrets.Application.Support
  alias Tejente.Knowledge.Secrets.Domain.Secret
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, %{secret_id: id}) do
    Context.run(fn ->
      actor = Context.resolve!(d, actor_id)
      :ok = Context.writable!(d)

      Support.transaction(d, fn tx -> cancel(d, tx, actor, id) end)
    end)
  end

  defp cancel(d, tx, actor, id) do
    secret =
      case d.secrets.get(tx, id) do
        %Secret{owner: owner} = secret when owner == actor.id -> secret
        _ -> Context.fail!(:not_found, "Secret not found")
      end

    case d.secrets.close(tx, secret.id, :cancelled, Context.now(d)) do
      :ok ->
        :ok = Support.log(d, tx, secret, :cancelled, actor.id)
        %{secret_id: secret.id}

      :gone ->
        Context.fail!(:invalid_transition, "That secret is no longer pending")
    end
  end
end
