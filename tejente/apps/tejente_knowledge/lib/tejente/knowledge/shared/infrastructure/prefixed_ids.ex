defmodule Tejente.Knowledge.Shared.Infrastructure.PrefixedIds do
  @moduledoc "Ids that carry their kind (`claim_…`, `gap_…`, `dispute_…`) so `decide` knows the target type: prefix + UUID."
  @behaviour Tejente.Knowledge.Shared.Domain.Ports.IdGenerator

  @impl true
  def next(_scope, prefix), do: "#{prefix}_#{Ecto.UUID.generate()}"
end
