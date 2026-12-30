defmodule Tejente.Knowledge.Shared.Infrastructure.EctoReadGroup do
  @moduledoc "The read group on PostgreSQL: `Sql.read_only/2`."
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.ReadGroup

  alias Tejente.Knowledge.Shared.Infrastructure.Sql

  @impl true
  def run(scope, fun), do: Sql.read_only(Sql.network(scope), fun)
end
