defmodule Tejente.Accounts.Shared.Infrastructure.Outbox do
  @moduledoc """
  Event bus of the Accounts context: events are stored in `accounts.domain_events`
  in the same transaction as the aggregates. Subscribers: `config :tejente_accounts, __MODULE__`.
  """
  use Tejente.EventBus.Outbox,
    otp_app: :tejente_accounts,
    repo: Tejente.Accounts.Shared.Infrastructure.Repo,
    prefix: "accounts"
end
