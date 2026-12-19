defmodule Tejente.EventBus.Test.DataCase do
  @moduledoc false
  use ExUnit.CaseTemplate

  alias Tejente.EventBus.TestRepo

  using do
    quote do
      alias Tejente.EventBus.Test.{Boom, Nobody, Outbox, SomethingHappened}
      alias Tejente.EventBus.TestRepo
      import Tejente.EventBus.Test.DataCase
    end
  end

  setup tags do
    pid = Ecto.Adapters.SQL.Sandbox.start_owner!(TestRepo, shared: not tags[:async])
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(pid) end)
    :ok
  end

  def publish(events),
    do: TestRepo.transaction(fn -> :ok = Tejente.EventBus.Test.Outbox.publish(events) end)

  def count(table),
    do: TestRepo.query!("SELECT count(*) FROM event_bus_test.#{table}").rows |> hd() |> hd()

  def deliveries do
    TestRepo.query!(
      "SELECT subscriber, status, attempts, last_error FROM event_bus_test.event_deliveries ORDER BY subscriber"
    ).rows
  end

  def uuid, do: Ecto.UUID.generate()
end
