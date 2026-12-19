defmodule Tejente.Networks.AdminLog.Domain do
  @moduledoc """
  The admin log of a network (SPRINT-042, ADR-078): what was done to its people, when, by whom, on whom and why.

  `record/3` is how a use case writes its entry: **inside its own transaction**, so the change and its entry
  are kept or lost together. Entries hold actor ids and metadata only, never an e-mail, a name, a password, a
  token or a key.
  """
  use Boundary,
    top_level?: true,
    type: :strict,
    deps: [Tejente.Shared, Tejente.Networks.Shared.Domain],
    exports: :all

  alias Tejente.Networks.AdminLog.Domain.Entry

  @spec record(map(), String.t(), map()) :: :ok | {:error, term()}
  def record(deps, network, attrs), do: deps.admin_log.record(Entry.new(network, attrs))
end
