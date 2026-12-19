{:ok, _} = Tejente.EventBus.TestRepo.start_link()
ExUnit.start(exclude: [:outbox_e2e])
Ecto.Adapters.SQL.Sandbox.mode(Tejente.EventBus.TestRepo, :manual)
