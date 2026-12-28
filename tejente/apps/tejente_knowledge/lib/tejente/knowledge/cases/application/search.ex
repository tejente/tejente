defmodule Tejente.Knowledge.Cases.Application.Search do
  @moduledoc """
  workflow case-search (WF21): the cases of the areas the actor sees, newest first. `cmd`: `area`, `states`
  (`open`, `done`, `cancelled`), `id` (of the workflow), `text` (in the name), `limit` (1–100, default 20) and
  `cursor`. Returns `{:ok, %{cases, total, next_cursor}}`.
  """
  alias Tejente.Knowledge.Cases.Application.Support
  alias Tejente.Knowledge.Cases.Domain.Case
  alias Tejente.Knowledge.Shared.Application.{Context, Deps, Page}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @default 20
  @max 100

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd \\ %{}, _opts \\ %{}),
    do: Context.run(fn -> search(d, actor_id, cmd) end)

  defp search(d, actor_id, cmd) do
    actor = Context.resolve!(d, actor_id)
    limit = Page.limit!(cmd[:limit], @default, @max)
    from = Page.cursor!(:case, cmd[:cursor], &match?({_at, _id}, &1))
    areas = Support.areas!(d, actor, cmd[:area])
    text = String.downcase(to_string(cmd[:text] || ""))

    matching =
      d.cases.list(d.scope, %{areas: areas, states: states!(cmd[:states])})
      |> Enum.filter(
        &(matches?(&1, cmd[:id]) and String.contains?(String.downcase(&1.name), text))
      )
      |> Enum.sort_by(&key/1)

    {shown, more} =
      matching |> Enum.filter(&(is_nil(from) or key(&1) > from)) |> Enum.split(limit)

    live = Support.live_numbers(d, shown |> Enum.map(& &1.area) |> Enum.uniq())

    %{
      cases: Enum.map(shown, &Support.summary(d, &1, live)),
      total: length(matching),
      next_cursor: if(more != [], do: Page.encode(:case, key(List.last(shown))))
    }
  end

  defp matches?(_c, nil), do: true
  defp matches?(c, workflow_id), do: c.workflow_id == workflow_id

  defp states!(states) when states in [nil, []], do: nil

  defp states!(states) do
    if Enum.all?(states, &(&1 in Case.states())),
      do: states,
      else: Context.fail!(:invalid_input, "state is #{Enum.join(Case.states(), ", ")}")
  end

  defp key(%Case{created_at: at, id: id}), do: {-DateTime.to_unix(at, :microsecond), id}
end
