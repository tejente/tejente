defmodule Tejente.Networks.Networks.Application.ListNetworks do
  @moduledoc """
  WB14: the instance admin lists every network with its status and how many members it has (the admin
  screen), whether it has and must have an OpenRouter key of its own (AIK6) and whether that key fails (AIK4), the terms of its AI credit (AIK7, OR21), whether
  it was born from open registration (OR3) and, for those with a date, when it is deleted and whether that waits for a notice that does not go out (OR14). Deleted networks stay listed as tombstones. Never claims, never member names.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Networks.Networks.Application.Permissions
  alias Tejente.Networks.Networks.Domain.{Expiry, Network}
  alias Tejente.Networks.Settings.Domain.AiCredit
  alias Tejente.Shared.Authorization

  @permission Permissions.fetch!("networks.network.list")

  @impl true
  def run(input, deps \\ deps()) do
    with :ok <- Authorization.authorize(input[:actor], @permission) do
      with_key = MapSet.new(deps.ai_keys.networks())
      failing = MapSet.new(deps.ai_keys.failing())
      expiries = Map.new(deps.expiries.list(), &{&1.network_id, &1})
      credits = credits(deps)

      {:ok,
       for n <- deps.repository.list() do
         %{
           id: n.id.value,
           name: n.name,
           status: n.status,
           origin: n.origin,
           expiry: expiry(expiries[n.id.value], deps),
           members: length(deps.memberships.list(n.id.value)),
           ai_key: %{
             required: Network.own_ai_key_required?(n),
             set: n.id.value in with_key,
             failing: n.id.value in failing,
             credit: credits[n.id.value]
           }
         }
       end}
    end
  end

  # the cap is read only when there is a credit that falls under it
  defp credits(deps) do
    case deps.ai_credits.list() do
      [] ->
        %{}

      credits ->
        cap = deps.registration.get().ai_monthly_cap_usd
        Map.new(credits, &{&1.network_id, AiCredit.terms(&1, cap)})
    end
  end

  defp expiry(nil, _deps), do: nil

  defp expiry(expiry, deps),
    do: %{
      ends_at: Expiry.ends_at(expiry, deps.clock.utc_now()),
      waiting?: Expiry.waiting?(expiry)
    }

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
