defmodule TejenteWeb.NetworkMemberships do
  @moduledoc """
  The adapter of `Tejente.Accounts.Users.Domain.NetworkMemberships`: `networks` lists the networks of the
  account that are not deleted, suspended ones included (AUTH21).
  """
  @behaviour Tejente.Accounts.Users.Domain.NetworkMemberships

  alias Tejente.Networks.Memberships.Application.ListMyNetworks

  @impl true
  def member?(user_id) do
    {:ok, networks} = ListMyNetworks.run(user_id)
    networks != []
  end
end
