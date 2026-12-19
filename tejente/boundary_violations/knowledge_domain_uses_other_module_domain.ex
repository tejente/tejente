# target: apps/tejente_knowledge/lib/tejente/knowledge/claims/domain/violation.ex
# expect: forbidden reference to Tejente\.Knowledge.Gaps.Domain
defmodule Tejente.Knowledge.Claims.Domain.Violation do
  # modules of one context share Tejente.Shared.Domain, never each other's domain;
  # crossing modules is the job of the application layer
  def callbacks, do: Tejente.Knowledge.Gaps.Domain.GapStore.behaviour_info(:callbacks)
end
