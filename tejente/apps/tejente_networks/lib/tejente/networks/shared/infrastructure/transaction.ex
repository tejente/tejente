defmodule Tejente.Networks.Shared.Infrastructure.Transaction do
  @moduledoc "Unit of work of the Networks context (aggregate rows + outbox rows)."
  use Tejente.EventBus.Transaction, repo: Tejente.Networks.Shared.Infrastructure.Repo
end
