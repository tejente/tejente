defmodule Tejente.Networks.Shared.Infrastructure do
  @moduledoc "Repo, outbox and transaction adapter of the Networks context."
  use Boundary, top_level?: true, deps: [Tejente.Shared, Tejente.EventBus], exports: :all
end
