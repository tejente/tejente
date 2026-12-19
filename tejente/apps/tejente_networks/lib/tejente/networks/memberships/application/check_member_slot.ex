defmodule Tejente.Networks.Memberships.Application.CheckMemberSlot do
  @moduledoc """
  AUTH14: before an account is created for a person, whether their place in the network is possible: the
  name valid and free (not a member's, not reserved by one who left, not promised to an open invitation),
  the kind and the roles valid. Nothing is written, so a refusal leaves nothing behind. `input`: `actor`
  (an admin of the network, or the instance admin), `network`, `actor_id`, `kind`, `roles`.
  """
  alias Tejente.Networks.Memberships.Application.Invitations

  @spec run(map(), map()) :: :ok | {:error, term()}
  def run(input, deps \\ deps()) do
    with {:ok, network, _who} <- Invitations.inviter(input, deps),
         net = network.id.value,
         :ok <- Invitations.valid_member_fields(deps, net, input),
         do: Invitations.actor_free?(deps, net, input[:actor_id])
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_networks, Tejente.Networks.Networks)
end
