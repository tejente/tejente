# target: apps/tejente_knowledge/lib/tejente/knowledge/claims/domain/violation.ex
# expect: forbidden reference to Ecto
defmodule Tejente.Knowledge.Claims.Domain.Violation do
  # the domain is pure: no Ecto, not even changesets
  def changeset(data), do: Ecto.Changeset.change(data)
end
