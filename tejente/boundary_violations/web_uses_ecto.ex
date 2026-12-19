# target: apps/tejente_web/lib/tejente_web/violation.ex
# expect: forbidden reference to Ecto
defmodule TejenteWeb.Violation do
  import Ecto.Query
  def q, do: from(r in "some_table", select: r.id)
end
