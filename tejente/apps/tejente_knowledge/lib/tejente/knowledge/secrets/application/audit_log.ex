defmodule Tejente.Knowledge.Secrets.Application.AuditLog do
  @moduledoc """
  OS11, OS12: the audit of the exchange, newest first, without content. A person reads what hangs from the
  secrets they sent; the administrator of the network reads all of it.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @limit 100

  @spec run(Deps.t(), String.t()) :: {:ok, [map()]} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id) do
    Context.run(fn ->
      actor = Context.resolve!(d, actor_id)
      filter = if actor[:admin] == true, do: :all, else: {:owner, actor.id}
      d.secrets.audit(d.scope, filter, @limit)
    end)
  end
end
