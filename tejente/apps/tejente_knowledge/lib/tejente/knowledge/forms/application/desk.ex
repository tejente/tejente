defmodule Tejente.Knowledge.Forms.Application.Desk do
  @moduledoc """
  One form for who decides in its area (FM25): state, visibility, daily limit, how many came today,
  its open links and whether a draft waits to be published. `cmd`: `id`.
  """
  alias Tejente.Knowledge.Forms.Application.Support
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd, _opts \\ %{}),
    do: Context.run(fn -> Deps.reading(d, fn -> desk(d, actor_id, cmd) end) end)

  defp desk(d, actor_id, cmd) do
    actor = Context.resolve!(d, actor_id)
    form = Support.decider!(d, actor, cmd[:id], d.scope)
    today = d.forms.day(d.scope, form.id, DateTime.to_date(Context.now(d)))

    %{
      id: form.id,
      area: form.area,
      name: form.name,
      state: form.state,
      visibility: form.visibility,
      daily_limit: form.daily_limit,
      sent_today: today.sent,
      version: form.version,
      draft_version: form.draft,
      links: Support.links_view(d, form.id)
    }
  end
end
