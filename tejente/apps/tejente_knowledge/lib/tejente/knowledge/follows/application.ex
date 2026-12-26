defmodule Tejente.Knowledge.Follows.Application do
  @moduledoc """
  Use cases of the workflow subscriptions (ADR-125): `workflow subscribe`, `subscriptions`, `subscription` and
  `unsubscribe`, always for the person who calls; `peek_stop` and `stop`, for who holds the link of a mail; and
  `send_mails`, the process that sends what waits.
  """
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [
      Tejente.Shared,
      Tejente.Knowledge.Shared.Domain,
      Tejente.Knowledge.Shared.Application,
      Tejente.Knowledge.Follows.Domain,
      Tejente.Knowledge.Cases.Domain,
      Tejente.Knowledge.Work.Domain,
      Tejente.Knowledge.Workflows.Domain,
      Tejente.Knowledge.Workflows.Application,
      Tejente.KnowledgeContracts
    ],
    exports: :all
end
