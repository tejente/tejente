defmodule Tejente.Knowledge.Onboarding.Application.Guide do
  @moduledoc """
  OG1 (ADR-130): `onboarding guide`. The guide of the caller — that of an administrator of the network or that of
  a member — and where the network is for them. It always works, and records that this person read it, unless the
  network is suspended. It does not undo a no.

  Returns `{:ok, %{role: "administrator" | "member", next: :first_answer | :second_person | :done, guide}}`.
  """
  alias Tejente.Knowledge.Onboarding.Application.{Guides, Progress}
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id), do: Context.run(fn -> guide(d, actor_id) end)

  defp guide(d, actor_id) do
    actor = Context.resolve!(d, actor_id)
    role = if Map.get(actor, :admin, false), do: :administrator, else: :member
    result = %{role: Atom.to_string(role), next: Progress.stage(d, actor, nil)}
    if Context.writable?(d), do: read(d, actor)
    Map.put(result, :guide, Guides.text(role))
  end

  defp read(d, actor) do
    d.uow.in_areas(d.scope, [], fn tx ->
      :ok = d.onboarding.mark_read(tx, actor.id, Context.now(d))
    end)
  end
end
