# target: apps/tejente_knowledge/lib/tejente/knowledge/claims/domain/violation.ex
# expect: forbidden reference to Tejente\.Knowledge.Shared.Infrastructure
defmodule Tejente.Knowledge.Claims.Domain.Violation do
  # the domain never reaches the repo
  def all, do: Tejente.Knowledge.Shared.Infrastructure.Repo.all("claims")
end
