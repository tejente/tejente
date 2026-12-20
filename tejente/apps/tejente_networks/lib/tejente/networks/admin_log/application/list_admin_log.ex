defmodule Tejente.Networks.AdminLog.Application.ListAdminLog do
  @moduledoc """
  ADM3, ADM4: the admin of a network reads what was done to its people. Nobody else, not even the instance
  admin without a membership or the admin of another network.

  `input`: `actor`, `network` and, optional, `actor_id` (who did it or on whom), `event`, `from` and `until`
  (date-times, inclusive), `cursor` (the `next_cursor` of the page before) and `limit` (1 to 100, default 20).
  Returns `{:ok, %{entries: [%{id, at, by, event, on, reason, detail}], total}}`, newest first; `total` counts
  every entry that matches, not only the page, and `next_cursor` is there when there are more.
  """
  alias Tejente.Networks.AdminLog.Domain.Entry
  alias Tejente.Networks.Memberships.Application.Invitations

  @default 20
  @max 100

  @spec run(map(), map()) :: {:ok, map()} | {:error, term()}
  def run(input, deps \\ deps()) do
    with {:ok, network, _caller} <- Invitations.admin_of(input, deps),
         net = network.id.value,
         {:ok, limit} <- limit(input[:limit]),
         {:ok, event} <- event(input[:event]),
         {:ok, from} <- date(input[:from], :from),
         {:ok, until} <- date(input[:until], :until),
         {:ok, before} <- before(deps, net, input[:cursor]) do
      filters = %{
        actor_id: input[:actor_id],
        event: event,
        from: from,
        until: until,
        before: before,
        limit: limit + 1
      }

      total = deps.admin_log.count(net, Map.drop(filters, [:before, :limit]))

      {:ok, Map.put(page(deps.admin_log.list(net, filters), limit), :total, total)}
    end
  end

  defp page(found, limit) do
    {entries, rest} = Enum.split(found, limit)
    result = %{entries: Enum.map(entries, &shown/1)}

    if rest == [],
      do: result,
      else: Map.put(result, :next_cursor, to_string(List.last(entries).id))
  end

  defp shown(entry), do: Map.take(entry, [:id, :at, :by, :event, :on, :reason, :detail])

  defp limit(nil), do: {:ok, @default}
  defp limit(n) when is_integer(n) and n in 1..@max, do: {:ok, n}
  defp limit(_other), do: invalid(:limit)

  defp event(nil), do: {:ok, nil}

  defp event(name) do
    name = to_string(name)
    if name in Entry.events(), do: {:ok, name}, else: invalid(:event)
  end

  defp date(nil, _field), do: {:ok, nil}
  defp date(%DateTime{} = at, _field), do: {:ok, at}

  defp date(text, field) when is_binary(text) do
    case DateTime.from_iso8601(text) do
      {:ok, at, _offset} -> {:ok, at}
      _ -> invalid(field)
    end
  end

  defp date(_other, field), do: invalid(field)

  # the cursor is the last entry of the page before, of this network
  defp before(_deps, _network, nil), do: {:ok, nil}

  defp before(deps, network, cursor) do
    with {id, ""} when id > 0 and id < 9_223_372_036_854_775_807 <- Integer.parse(cursor),
         %{} = entry <- deps.admin_log.get(network, id) do
      {:ok, Map.take(entry, [:at, :id])}
    else
      _ -> invalid(:cursor)
    end
  end

  defp invalid(field), do: {:error, {:invalid, __MODULE__, field}}

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
