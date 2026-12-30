defmodule Tejente.Knowledge.Forms.Application.Overview do
  @moduledoc """
  The forms of a member on the web (FM24). `fill`: the published ones `list` gives them (FM14), with id,
  name and description. `managed`: every form of the areas they decide in, with its state and how many wait
  in its bag. The forms are read once, what waits once, and each area is judged once.

  `cmd`: none. Returns `{:ok, %{fill: [...], managed: [...]}}`.
  """
  alias Tejente.Knowledge.Forms.Application.Support
  alias Tejente.Knowledge.Forms.Domain.Form
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @order %{published: 0, paused: 1, draft: 2, archived: 3}

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd \\ %{}, _opts \\ %{}),
    do: Context.run(fn -> Deps.reading(d, fn -> overview(d, actor_id, cmd) end) end)

  defp overview(d, actor_id, _cmd) do
    actor = Context.resolve!(d, actor_id)
    forms = d.forms.list(d.scope, %{states: Form.states()})

    areas =
      for id <- forms |> Enum.map(& &1.area) |> Enum.uniq(),
          area = d.areas.get(d.scope, id),
          into: %{},
          do: {id, Support.standing(d, actor, area)}

    forms = Enum.filter(forms, &Map.has_key?(areas, &1.area))

    %{fill: fill(forms, areas), managed: managed(d, forms, areas)}
  end

  defp fill(forms, areas) do
    for form <- forms,
        area = areas[form.area],
        Support.takes?(form, area.record),
        Support.listed?(form, area) do
      Context.compact(%{id: form.id, name: form.name, description: form.description})
    end
  end

  defp managed(d, forms, areas) do
    decided = for {id, %{decides?: true}} <- areas, do: id

    waiting =
      if decided == [],
        do: %{},
        else: d.scope |> d.forms.waiting(%{areas: decided}) |> Map.new(&{&1.form_id, &1})

    for form <- Enum.sort_by(forms, &@order[&1.state]), form.area in decided do
      bag = waiting[form.id] || %{count: 0, since: nil}

      %{
        id: form.id,
        area: form.area,
        name: form.name,
        state: form.state,
        waiting: bag.count,
        since: bag.since
      }
    end
  end
end
