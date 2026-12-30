defmodule Tejente.Knowledge.Pending.Application.Sources do
  @moduledoc "The registered sources of `pending`, in the order their types are listed (PN10)."
  alias Tejente.Knowledge.Pending.Application.Sources.{
    Access,
    Case,
    Decision,
    Document,
    Expiring,
    Form,
    Gap,
    Handoff,
    Pointer,
    SkillUpdate,
    Work,
    Workflow
  }

  def all,
    do: [
      Decision,
      Handoff,
      Expiring,
      Gap,
      Work,
      Document,
      SkillUpdate,
      Access,
      Pointer,
      Workflow,
      Case,
      Form
    ]
end
