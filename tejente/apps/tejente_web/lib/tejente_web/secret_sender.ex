defmodule TejenteWeb.SecretSender do
  @moduledoc """
  Who sent a one-time secret, taken from the account and the network (OS18): never from anything the sender
  typed. `:error` when that person no longer acts in the network under that id.
  """
  alias Tejente.Accounts.Users.Application.FindEmails
  alias Tejente.Networks.Memberships.Application.{ListDirectory, ListMyNetworks}
  alias Tejente.Shared.Actor

  @spec find(String.t(), String.t(), String.t()) ::
          {:ok, %{name: String.t(), email: String.t(), network_name: String.t()}} | :error
  def find(user_id, actor_id, network) do
    with {:ok, networks} <- ListMyNetworks.run(user_id),
         %{} = mine <- Enum.find(networks, &(&1.id == network and &1.actor_id == actor_id)),
         {:ok, %{members: members}} <-
           ListDirectory.run(%{actor: Actor.system(), network: network}),
         %{name: name} <- Enum.find(members, &(&1.actor_id == actor_id)),
         {:ok, %{^user_id => email}} <-
           FindEmails.run(%{actor: Actor.system(), user_ids: [user_id]}) do
      {:ok, %{name: name, email: email, network_name: mine.name}}
    else
      _ -> :error
    end
  end
end
