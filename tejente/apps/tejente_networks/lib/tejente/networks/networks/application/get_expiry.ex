defmodule Tejente.Networks.Networks.Application.GetExpiry do
  @moduledoc """
  OR13: when a network is deleted, for the notice its screens show: the date during the last 7 days, and nil before,
  or when it never ends. Whoever asks is a member: the delivery edge shows it to its administrators. `input`: `network`.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Networks.Networks.Domain.Expiry

  @impl true
  def run(%{network: network}, deps \\ deps()) do
    now = deps.clock.utc_now()

    with %Expiry{} = expiry <- deps.expiries.get(network),
         true <- Expiry.near?(expiry, now) do
      {:ok, Expiry.ends_at(expiry, now)}
    else
      _ -> {:ok, nil}
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
