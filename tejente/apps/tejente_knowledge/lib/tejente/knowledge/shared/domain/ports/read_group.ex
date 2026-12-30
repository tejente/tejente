defmodule Tejente.Knowledge.Shared.Domain.Ports.ReadGroup do
  @moduledoc """
  Several reads of one network that share a transaction (PF38, ADR-149). `fun` only reads through the stores:
  no write, no unit of work, and nothing outside the server (the adapters of those refuse or say so).
  """
  alias Tejente.Knowledge.Shared.Domain.Scope

  @doc "Runs `fun` and answers what it answers; what it raises is raised."
  @callback run(Scope.t(), (-> result)) :: result when result: term()
end
