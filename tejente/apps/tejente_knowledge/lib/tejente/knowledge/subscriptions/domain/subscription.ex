defmodule Tejente.Knowledge.Subscriptions.Domain.Subscription do
  @moduledoc """
  A recipient's subscription (ADR-012). `target` is
  `%{claim: id}`, `%{area: id, tag: tag | nil}` or
  `%{query: text, vector: [float], model: name, areas: [id] | nil}`.
  """
  defstruct [:id, :recipient, :target, :until, events: [:change, :expiry, :dispute, :suspicion]]

  @type event :: :change | :expiry | :dispute | :suspicion
  @type t :: %__MODULE__{}
end
