defmodule Tejente.Knowledge.Onboarding.Application.Decline do
  @moduledoc """
  OG2 (ADR-130): `onboarding decline`. This person does not want to be offered it: it holds for all their agents,
  and repeating it changes nothing. Refused while the network is suspended.
  """
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t()) :: {:ok, %{declined: true}} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id), do: Context.run(fn -> decline(d, actor_id) end)

  defp decline(d, actor_id) do
    actor = Context.resolve!(d, actor_id)
    :ok = Context.writable!(d)

    d.uow.in_areas(d.scope, [], fn tx ->
      :ok = d.onboarding.mark_declined(tx, actor.id, Context.now(d))
    end)

    %{declined: true}
  end
end
