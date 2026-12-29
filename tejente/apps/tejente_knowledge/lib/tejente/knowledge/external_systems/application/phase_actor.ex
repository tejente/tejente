defmodule Tejente.Knowledge.ExternalSystems.Application.PhaseActor do
  @moduledoc """
  Who a system is where the history and the events say who did something (ADR-143): its id, of a kind of its
  own. It is not an actor of the network nor the system actor: it has no role, no permission and no member.
  """
  def of(system_id), do: %{id: system_id, kind: :external_system, roles: []}
end
