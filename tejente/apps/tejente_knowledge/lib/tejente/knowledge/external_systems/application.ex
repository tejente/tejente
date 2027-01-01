defmodule Tejente.Knowledge.ExternalSystems.Application do
  @moduledoc """
  Use cases of external systems (ADR-141). Every one is for an administrator of the network by membership,
  asked for again on each call, never an agent key.
  """
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [
      Tejente.Shared,
      Tejente.Knowledge.Shared.Domain,
      Tejente.Knowledge.Shared.Application,
      Tejente.Knowledge.ExternalSystems.Domain,
      Tejente.Knowledge.Cases.Domain,
      Tejente.Knowledge.Claims.Domain,
      Tejente.Knowledge.Work.Domain,
      Tejente.Knowledge.Work.Application,
      Tejente.Knowledge.Handoffs.Application,
      Tejente.Knowledge.Cases.Application,
      Tejente.Knowledge.Forms.Application,
      Tejente.Knowledge.Forms.Domain,
      Tejente.Knowledge.Workflows.Domain,
      Logger
    ],
    exports: :all
end
