defmodule Tejente.Networks.Memberships.Application.SetWakePreference do
  @moduledoc """
  MC19: a person says whether `whoami` offers their agents the listener in a network. Only their own
  membership, and only the person: an agent does not ask to be woken on their behalf.

  `input`: `actor`, `network`, `wake`.
  """
  alias Tejente.Networks.Memberships.Application.Permissions
  alias Tejente.Shared.Actor

  @permission Permissions.fetch!("networks.member.wake")

  @spec run(map(), map()) :: :ok | {:error, :not_member | {:forbidden, String.t()}}
  def run(input, deps \\ deps()) do
    with %Actor{kind: :user} = actor <- input[:actor],
         :ok <- Tejente.Shared.Authorization.authorize(actor, @permission),
         :ok <-
           deps.memberships.set_wake(
             input[:network],
             Actor.principal_id(actor),
             input[:wake] == true
           ) do
      :ok
    else
      {:error, :not_found} -> {:error, :not_member}
      {:error, reason} -> {:error, reason}
      _ -> {:error, {:forbidden, @permission}}
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
