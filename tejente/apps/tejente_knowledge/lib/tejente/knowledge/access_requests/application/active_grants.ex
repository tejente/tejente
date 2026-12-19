defmodule Tejente.Knowledge.AccessRequests.Application.ActiveGrants do
  @moduledoc """
  The grants not yet closed, per beneficiary, as the `NetworkConfig` carries them (AR5). Whether each is
  still in force is decided on every check by the clock of the network, not here.
  """
  alias Tejente.Knowledge.Shared.Application.Deps

  @spec run(Deps.t()) :: %{String.t() => [map()]}
  def run(%Deps{} = d) do
    d.access_requests.list_grants(d.scope, %{states: [:active]})
    |> Enum.map(&Map.take(&1, [:id, :area, :level, :until, :granted_by, :request, :beneficiary]))
    |> Enum.group_by(& &1.beneficiary)
  end
end
