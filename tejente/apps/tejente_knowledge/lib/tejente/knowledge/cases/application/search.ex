defmodule Tejente.Knowledge.Cases.Application.Search do
  @moduledoc """
  workflow case-search (WF21): the cases of the areas the actor sees, newest first. `cmd`: `area`, `states`
  (`open`, `done`, `cancelled`), `id` (of the workflow), `text` (in the name), `limit` (1–100, default 20) and
  `cursor`. Returns `{:ok, %{cases, total, next_cursor}}`.

  The cases are read as light rows (`CaseRow`), only those of the page are loaded whole and the works they
  stand on are read once for all of them (PF34, PF36).
  """
  alias Tejente.Knowledge.Cases.Application.Support
  alias Tejente.Knowledge.Cases.Domain.Case
  alias Tejente.Knowledge.Shared.Application.{Context, Deps, Page}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @default 20
  @max 100

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd \\ %{}, _opts \\ %{}),
    do: Context.run(fn -> Deps.reading(d, fn -> search(d, actor_id, cmd) end) end)

  defp search(d, actor_id, cmd) do
    actor = Context.resolve!(d, actor_id)
    limit = Page.limit!(cmd[:limit], @default, @max)
    from = Page.cursor!(:case, cmd[:cursor], &match?({_at, _id}, &1))
    areas = Support.areas!(d, actor, cmd[:area])
    text = String.downcase(to_string(cmd[:text] || ""))

    states = states!(cmd[:states])
    wanted? = &(matches?(&1, cmd[:id]) and String.contains?(String.downcase(&1.name), text))

    matching =
      d.cases.list_rows(d.scope, %{areas: areas, states: states})
      |> Enum.filter(wanted?)
      |> Enum.sort_by(&key/1)

    {shown, more} =
      matching |> Enum.filter(&(is_nil(from) or key(&1) > from)) |> Enum.split(limit)

    cases = load(d, shown, areas, states, wanted?)
    live = Support.live_numbers(d, cases |> Enum.map(& &1.area) |> Enum.uniq())
    named = Support.named_by(d, cases)

    %{
      cases: Enum.map(cases, &Support.summary(d, &1, live, named)),
      total: length(matching),
      next_cursor: if(more != [], do: Page.encode(:case, key(List.last(shown))))
    }
  end

  # Only the cases of the page are loaded whole. One that changed since its row was read is shown only if it
  # still matches; the page is then shorter.
  defp load(d, shown, areas, states, wanted?) do
    ids = Enum.map(shown, & &1.id)
    whole = Map.new(d.cases.get_many(d.scope, ids), &{&1.id, &1})

    for id <- ids,
        c = whole[id],
        (c && c.area in areas) and (is_nil(states) or c.state in states),
        wanted?.(c),
        do: c
  end

  defp matches?(_c, nil), do: true
  defp matches?(c, workflow_id), do: c.workflow_id == workflow_id

  defp states!(states) when states in [nil, []], do: nil

  defp states!(states) do
    if Enum.all?(states, &(&1 in Case.states())),
      do: states,
      else: Context.fail!(:invalid_input, "state is #{Enum.join(Case.states(), ", ")}")
  end

  defp key(%{created_at: at, id: id}), do: {-DateTime.to_unix(at, :microsecond), id}
end
