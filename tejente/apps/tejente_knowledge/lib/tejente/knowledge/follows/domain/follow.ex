defmodule Tejente.Knowledge.Follows.Domain.Follow do
  @moduledoc """
  The subscription of one person to one workflow (WF39). Pure. `events` is a list of
  `%{event: name, phases: [name] | nil}`, one per name; no phases means every phase. An entry may also have its
  own `title` and `body` (WF49). It has no end date.
  """
  alias Tejente.Knowledge.Work.Domain.Work

  @enforce_keys [:id, :recipient, :workflow_id, :area, :created_at]
  defstruct [:id, :recipient, :workflow_id, :area, :created_at, :updated_at, events: []]

  @type entry :: %{
          required(:event) => String.t(),
          required(:phases) => [String.t()] | nil,
          optional(:title) => String.t(),
          optional(:body) => String.t()
        }
  @type t :: %__MODULE__{}

  def new(attrs),
    do: %__MODULE__{
      id: attrs.id,
      recipient: attrs.recipient,
      workflow_id: attrs.workflow_id,
      area: attrs.area,
      events: by_name([], attrs.events),
      created_at: attrs.at,
      updated_at: attrs.at
    }

  @doc "Adds `entries`; the ones of a name already there take its place."
  def add(%__MODULE__{} = follow, entries, at),
    do: %{follow | events: by_name(follow.events, entries), updated_at: at}

  def replace(%__MODULE__{} = follow, entries, at),
    do: %{follow | events: by_name([], entries), updated_at: at}

  defp by_name(old, new) do
    Enum.reduce(new, old, fn entry, acc ->
      case Enum.find_index(acc, &(&1.event == entry.event)) do
        nil -> acc ++ [entry]
        at -> List.replace_at(acc, at, entry)
      end
    end)
  end

  @doc "The own title and body of `name`, or nil with neither."
  def template(%__MODULE__{events: events}, name) do
    entry = Enum.find(events, &(&1.event == name)) || %{}
    template = Map.take(entry, [:title, :body])
    if template != %{}, do: template
  end

  @doc "Whether `name` happening in `phase` (nil for a change of the workflow) was asked for."
  def wants?(%__MODULE__{events: events}, name, phase) do
    case Enum.find(events, &(&1.event == name)) do
      nil -> false
      %{phases: nil} -> true
      %{phases: phases} -> Enum.any?(phases, &Work.same_phase?(phase, &1))
    end
  end
end
