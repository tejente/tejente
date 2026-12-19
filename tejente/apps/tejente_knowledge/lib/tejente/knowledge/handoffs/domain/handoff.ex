defmodule Tejente.Knowledge.Handoffs.Domain.Handoff do
  @moduledoc """
  A request passed from one actor to another or to a role (ADR-046), about one thing of the
  network. Private to its two sides and deleted when it expires. Pure.

  `to` is an actor id or a role; `agent` (`%{id, name}`) is the key it was meant for, a
  preference and not a permission. A `viewer` is `%{id, roles}`; a `key` is `%{id, name}`.
  """
  @enforce_keys [:id, :sender, :to, :anchor, :area, :expires_at]
  defstruct [
    :id,
    :sender,
    :to,
    :agent,
    :anchor,
    :area,
    :created_at,
    :expires_at,
    :supersedes,
    :superseded_by,
    messages: [],
    acks: [],
    status: :open
  ]

  @type t :: %__MODULE__{}

  def recipient?(%__MODULE__{to: to}, viewer), do: to == viewer.id or to in viewer.roles

  @doc "Whether the viewer is one of its two sides (HO2)."
  def participant?(handoff, viewer),
    do: handoff.sender == viewer.id or recipient?(handoff, viewer)

  def expired?(%__MODULE__{expires_at: at}, now), do: DateTime.compare(at, now) != :gt

  @doc "Adds a message; whoever it is for has it to read again."
  def add_message(%__MODULE__{messages: messages} = handoff, message),
    do: %{handoff | messages: messages ++ [message], status: :open}

  @doc "Records who took it, up to the messages there are now."
  def acknowledge(%__MODULE__{acks: acks, messages: messages} = handoff, ack, done?) do
    status = if done?, do: :done, else: :acknowledged
    %{handoff | acks: acks ++ [Map.put(ack, :seen, length(messages))], status: status}
  end

  @doc """
  Whether the sender of a new handoff to `to` about `anchor` may replace this one (HO10): its own,
  alive, nobody took it, the recipient did not answer and it was not replaced. `:not_found` hides
  somebody else's and an expired one; the other reasons say what stops it (HO13).
  """
  def supersedable(%__MODULE__{} = handoff, %{sender: sender, to: to, anchor: anchor}, now) do
    cond do
      handoff.sender != sender or expired?(handoff, now) -> {:error, :not_found}
      handoff.status == :superseded -> {:error, :already_superseded}
      handoff.acks != [] -> {:error, :acknowledged}
      Enum.any?(handoff.messages, &(not &1.from_sender?)) -> {:error, :replied}
      handoff.to != to -> {:error, :other_recipient}
      handoff.anchor != anchor -> {:error, :other_anchor}
      true -> :ok
    end
  end

  def superseded?(%__MODULE__{status: status}), do: status == :superseded

  def supersede(%__MODULE__{} = handoff, by_id),
    do: %{handoff | status: :superseded, superseded_by: by_id}

  @doc """
  Whether it waits for this key (HO4): the last message is for the viewer's side, this key did
  not write it and nobody has taken it since. `available` are the keys the viewer still offers:
  a handoff meant for one of them waits only for that one.
  """
  def pending?(%__MODULE__{} = handoff, viewer, key, available \\ []) do
    last = List.last(handoff.messages)

    handoff.status == :open and addressed?(handoff, last, viewer) and
      not (last.by == viewer.id and last.key_id == key.id) and
      not Enum.any?(handoff.acks, &(&1.seen >= length(handoff.messages))) and
      for_this_key?(handoff, last, key, available)
  end

  # From the sender it goes to the recipients; from a recipient, back to the sender.
  defp addressed?(handoff, %{from_sender?: true}, viewer), do: recipient?(handoff, viewer)
  defp addressed?(handoff, _reply, viewer), do: handoff.sender == viewer.id

  defp for_this_key?(%{agent: nil}, _last, _key, _available), do: true
  defp for_this_key?(_handoff, %{from_sender?: false}, _key, _available), do: true

  defp for_this_key?(%{agent: agent}, _last, key, available),
    do: agent.id == key.id or agent.id not in available
end
