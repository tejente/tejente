defmodule Tejente.Networks.Memberships.Domain.InvitationRepository do
  @moduledoc "Port for invitations."
  alias Tejente.Networks.Memberships.Domain.Invitation

  @callback save(Invitation.t()) :: :ok | {:error, term()}
  @doc "Replaces the stored invitation with the same id."
  @callback update(Invitation.t()) :: :ok | {:error, :not_found}
  @callback search_by_hash(token_hash :: String.t()) :: Invitation.t() | nil
  @callback get(network_id :: String.t(), id :: String.t()) :: Invitation.t() | nil
  @doc "The invitations of a network, newest first."
  @callback list(network_id :: String.t()) :: [Invitation.t()]
  @doc "The same invitation with its row locked until the transaction ends (concurrent accepts)."
  @callback get_locked(token_hash :: String.t()) :: Invitation.t() | nil
  @callback delete_all(network_id :: String.t()) :: :ok
end
