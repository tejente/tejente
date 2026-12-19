defmodule Tejente.Knowledge.Shared.Infrastructure.Transaction do
  @moduledoc "Unit of work of the Knowledge context (aggregate rows + outbox rows)."
  use Tejente.EventBus.Transaction, repo: Tejente.Knowledge.Shared.Infrastructure.Repo
end
