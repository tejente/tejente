defmodule Tejente.Knowledge.Work.Domain.Dependency do
  @moduledoc """
  A work waits for another (SPRINT-144): `work_id` depends on `depends_on`. It is kept apart from the work, so
  an earlier release loads a work that has some, and it is never deleted: it is also the history of the
  dependencies and what was told about them.

  * `removed_by`, `removed_at`: who took it off and when; a removed one holds nothing back.
  * `owes_free`: it made the work wait and nobody has been told yet that the work is free.
  * `freed_by`: who left the work with nothing to wait for by taking it off; they are not told.
  * `stuck_told_at`: when it was told that the other work will not be done.
  """
  @enforce_keys [:id, :work_id, :depends_on, :added_by, :added_at]
  defstruct [
    :id,
    :work_id,
    :depends_on,
    :added_by,
    :added_at,
    :removed_by,
    :removed_at,
    :freed_by,
    :stuck_told_at,
    owes_free: false
  ]

  @type t :: %__MODULE__{}
end
