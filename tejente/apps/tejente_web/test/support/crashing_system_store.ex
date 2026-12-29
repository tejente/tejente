defmodule TejenteWeb.Test.CrashingSystemStore do
  @moduledoc "External systems on Postgres, except that writing one crashes, as a lost database would."
  @behaviour Tejente.Knowledge.ExternalSystems.Domain.SystemStore

  alias Tejente.Knowledge.ExternalSystems.Infrastructure.EctoSystemStore, as: Store

  @impl true
  def insert(_tx, _system), do: raise("the database is gone")
  @impl true
  def update(_tx, _system), do: raise("the database is gone")

  @impl true
  defdelegate get(reader, id), to: Store
  @impl true
  defdelegate list(reader), to: Store
  @impl true
  defdelegate add_pin(tx, pin), to: Store
  @impl true
  defdelegate retire_pins(tx, system_id, now), to: Store
  @impl true
  defdelegate purge_pins(tx, before), to: Store
  @impl true
  defdelegate count_pins(reader, by, value, since), to: Store
  @impl true
  defdelegate claim_attempt(tx, system_id, requester, now, max), to: Store
  @impl true
  defdelegate live_pin?(reader, system_id, requester, now, max), to: Store
  @impl true
  defdelegate use_pin(tx, id, now), to: Store
  @impl true
  defdelegate log(tx, entry), to: Store
  @impl true
  defdelegate history(reader, system_id), to: Store
end
