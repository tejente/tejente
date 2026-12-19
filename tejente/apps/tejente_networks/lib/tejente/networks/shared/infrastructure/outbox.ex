defmodule Tejente.Networks.Shared.Infrastructure.Outbox do
  @moduledoc """
  Event bus of the Networks context: events are stored in `networks.domain_events`
  in the same transaction as the aggregates. Subscribers: `config :tejente_networks, __MODULE__`.
  """
  use Tejente.EventBus.Outbox,
    otp_app: :tejente_networks,
    repo: Tejente.Networks.Shared.Infrastructure.Repo,
    prefix: "networks"
end
