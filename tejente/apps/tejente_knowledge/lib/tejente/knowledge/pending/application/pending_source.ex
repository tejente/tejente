defmodule Tejente.Knowledge.Pending.Application.PendingSource do
  @moduledoc """
  One kind of pending thing (PN10). To add one, write a module of this behaviour and list it in
  `Tejente.Knowledge.Pending.Application.Sources`.

  `items/3` answers the items of the query, with what orders and filters them, and no text: it must list
  only what the actor sees and, when something is another source's matter too, name it in `covers`. With
  `:all` it lists them; with items of a tray (PN14) it answers those of them that are still pending and
  visible, reading only those objects, never a whole table.

  `present/3` fills `summary` (one line, only what the actor already sees) and `closes_with` (`%{tool,
  action, arguments, needs, ...}`: the call that closes it, which `pending` never runs) of the items of the
  page served. `events/0` are the event types after which the items may change. `next_change/2`, when the
  items change by time alone, is the next instant at which they do.
  """
  alias Tejente.Knowledge.Pending.Application.Query
  alias Tejente.Knowledge.Pending.Domain.Item
  alias Tejente.Knowledge.Shared.Application.Deps

  @callback type() :: Item.type()
  @callback permission() :: String.t()
  @callback events() :: [String.t()]
  @callback items(Deps.t(), Query.t(), :all | [Item.t()]) :: [Item.t()]
  @callback present(Deps.t(), Query.t(), [Item.t()]) :: [Item.t()]
  @callback next_change(Deps.t(), Query.t()) :: DateTime.t() | nil
  @optional_callbacks next_change: 2

  @summary 160

  @doc "The most a summary is long, in characters."
  def summary_length, do: @summary

  @doc "A text as one line of at most #{@summary} characters."
  def line(text) do
    text = text |> to_string() |> String.replace(~r/\s+/u, " ") |> String.trim()

    if String.length(text) > @summary,
      do: String.slice(text, 0, @summary - 1) <> "…",
      else: text
  end

  @doc "The call that closes an item: `tool` with `action` and the arguments already known; `needs`, the rest."
  def closes(tool, action, arguments, needs, extra \\ %{}) do
    Map.merge(
      %{
        tool: tool,
        action: action,
        arguments: Map.put(arguments, "action", action),
        needs: needs
      },
      extra
    )
  end

  @doc "The first event of each stream `prefix:id`, to tell since when something waits."
  def first_events(%Deps{} = d, prefix, ids) do
    found = d.events.first_of(d.scope, Enum.map(ids, &"#{prefix}:#{&1}"), nil)
    Map.new(ids, &{&1, found["#{prefix}:#{&1}"]})
  end
end
