# target: apps/tejente_knowledge/lib/tejente/knowledge/claims/application/violation.ex
# expect: forbidden reference to Tejente\.Knowledge.Shared.Infrastructure
defmodule Tejente.Knowledge.Claims.Application.Violation do
  # use cases get their adapters injected (Tejente.Shared.Deps), never the repo
  def all, do: Tejente.Knowledge.Shared.Infrastructure.Repo.all("claims")
end
