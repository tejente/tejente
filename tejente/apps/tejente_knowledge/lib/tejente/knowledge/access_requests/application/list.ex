defmodule Tejente.Knowledge.AccessRequests.Application.List do
  @moduledoc """
  AR2: the requests of the actor (with their grants) and, for who decides in an area, those of that area.
  `cmd`: `state`, `area`, `limit` (1–100, default 20), `cursor` (the last id of the page before). Oldest first.
  """
  alias Tejente.Knowledge.AccessRequests.Application.Support
  alias Tejente.Knowledge.Shared.Application.{Context, Deps}
  alias Tejente.Knowledge.Shared.Domain.DomainError

  @default 20
  @max 100

  @spec run(Deps.t(), String.t(), map(), map()) :: {:ok, map()} | {:error, DomainError.t()}
  def run(%Deps{} = d, actor_id, cmd \\ %{}, _opts \\ %{}),
    do: Context.run(fn -> list(d, actor_id, cmd) end)

  defp list(d, actor_id, cmd) do
    actor = Context.resolve!(d, actor_id)
    limit = limit!(cmd[:limit])

    decided =
      for a <- d.areas.tree(d.scope, nil), Support.decides?(d, actor, a.id), into: MapSet.new() do
        a.id
      end

    all =
      d.access_requests.list_requests(d.scope, %{})
      |> Enum.filter(
        &((&1.requester == actor.id or &1.area in decided) and
            (is_nil(cmd[:area]) or &1.area == cmd.area))
      )

    matching =
      all
      |> Enum.map(&Support.view(d, &1))
      |> Enum.filter(&(is_nil(cmd[:state]) or &1.state == cmd.state))

    {page, rest} = matching |> after_cursor(cmd[:cursor]) |> Enum.split(limit)
    items = Enum.map(page, &Map.put(&1, :mine, &1.requester == actor.id))
    result = %{requests: items, total: length(matching)}

    if rest == [], do: result, else: Map.put(result, :next_cursor, List.last(page).id)
  end

  defp limit!(nil), do: @default
  defp limit!(n) when is_integer(n) and n >= 1 and n <= @max, do: n
  defp limit!(_), do: Context.fail!(:invalid_input, "limit must be between 1 and #{@max}")

  defp after_cursor(items, nil), do: items

  defp after_cursor(items, cursor) do
    case Enum.split_while(items, &(&1.id != cursor)) do
      {_, [_found | rest]} -> rest
      _ -> Context.fail!(:invalid_cursor, "Unknown cursor: start again without one")
    end
  end
end
