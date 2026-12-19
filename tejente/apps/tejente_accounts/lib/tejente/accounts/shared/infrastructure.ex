defmodule Tejente.Accounts.Shared.Infrastructure do
  @moduledoc "Repo, outbox and transaction adapter of the Accounts context."
  use Boundary, top_level?: true, deps: [Tejente.Shared, Tejente.EventBus], exports: :all
end
