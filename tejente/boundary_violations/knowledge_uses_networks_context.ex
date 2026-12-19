# target: apps/tejente_knowledge/lib/tejente/knowledge/claims/application/violation.ex
# expect: (forbidden reference to Tejente\.Networks|Tejente\.Networks\..* is undefined|module Tejente\.Networks\..* is not available)
defmodule Tejente.Knowledge.Claims.Application.Violation do
  # a context never calls another context: only its *_contracts events
  def all, do: Tejente.Networks.Shared.Infrastructure.Repo.all("networks")
end
