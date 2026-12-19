defmodule TejenteWeb.OAuthMembers do
  @moduledoc """
  Whether a person belongs to a network, for the PIN of the OAuth door (OA3). The `accounts` context
  does not know the networks: it names this module in its config and asks it.
  """
  alias Tejente.Networks.Memberships.Application.ResolveMember

  @spec member?(String.t(), String.t()) :: boolean()
  def member?(user_id, network) do
    match?({:ok, _member}, ResolveMember.run(%{user_id: user_id, network: network}))
  end
end
