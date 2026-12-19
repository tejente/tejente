# target: apps/tejente_knowledge/lib/tejente/knowledge/claims/domain/violation.ex
# expect: forbidden reference to Tejente\.EventBus
defmodule Tejente.Knowledge.Claims.Domain.Violation do
  # aggregates return {aggregate, events}; publishing is the use case's job
  def publish(events), do: Tejente.EventBus.InMemory.publish(events)
end
