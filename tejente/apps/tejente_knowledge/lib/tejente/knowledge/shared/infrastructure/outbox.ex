defmodule Tejente.Knowledge.Shared.Infrastructure.Outbox do
  @moduledoc """
  Event bus of the Knowledge context: events are stored in `knowledge.domain_events`
  in the same transaction as the aggregates. Subscribers: `config :tejente_knowledge, __MODULE__`.
  """
  use Tejente.EventBus.Outbox,
    otp_app: :tejente_knowledge,
    repo: Tejente.Knowledge.Shared.Infrastructure.Repo,
    prefix: "knowledge"
end
