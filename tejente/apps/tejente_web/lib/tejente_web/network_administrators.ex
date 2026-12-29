defmodule TejenteWeb.NetworkAdministrators do
  @moduledoc """
  Whether whoever asks is, now, an administrator of the network by membership (XS2, ADR-141): asked on each
  call, so who stops being one can do nothing with a page still open. Never an agent key.
  """
  @behaviour Tejente.Knowledge.ExternalSystems.Domain.Administrators

  alias Tejente.Accounts.Users.Application.FindEmails
  alias Tejente.Networks.Memberships.Application.ResolveMember
  alias Tejente.Shared.Actor

  @impl true
  def find(scope, %Actor{kind: :user} = actor) do
    user_id = Actor.principal_id(actor)

    with {:ok, %{admin: true, actor: %{id: actor_id}}} <-
           ResolveMember.run(%{user_id: user_id, network: scope.network_id}),
         {:ok, %{^user_id => email}} <-
           FindEmails.run(%{actor: Actor.system(), user_ids: [user_id]}) do
      {:ok, %{actor_id: actor_id, email: email}}
    else
      _ -> :error
    end
  end

  def find(_scope, _actor), do: :error
end
