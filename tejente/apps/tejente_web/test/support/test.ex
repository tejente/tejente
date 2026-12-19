defmodule TejenteWeb.Test do
  @moduledoc "Boundary for web test support (may touch every context's infrastructure)."
  use Boundary, top_level?: true, check: [in: false, out: false]

  @repos [
    # hex:repo_list
    Tejente.Networks.Shared.Infrastructure.Repo,
    Tejente.Knowledge.Shared.Infrastructure.Repo,
    Tejente.Accounts.Shared.Infrastructure.Repo
  ]
  @outboxes [
    # hex:outbox_list
    Tejente.Networks.Shared.Infrastructure.Outbox,
    Tejente.Knowledge.Shared.Infrastructure.Outbox,
    Tejente.Accounts.Shared.Infrastructure.Outbox
  ]

  def repos, do: @repos

  @doc "Delivers every due event of every outbox until nothing is left (deterministic R7)."
  def drain_all do
    result = Enum.map(@outboxes, &Tejente.EventBus.drain/1)
    if Enum.any?(result, &(&1.done > 0)), do: drain_all(), else: :ok
  end
end
