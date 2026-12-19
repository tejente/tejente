defmodule TejenteWeb.TodayAgents do
  @moduledoc """
  The agents of the person of a screen, as the «Today» screen reads them (PN22): their API keys that work
  in the network and their live OAuth connections, each with the deps of the network as that key reaches it
  (RP16) and the permissions of the sources of `pending` it holds, as its own request would have them
  (ADR-034). Composed here: the contexts never call each other.
  """
  alias Tejente.Accounts.ApiKeys.Application.ListApiKeys
  alias Tejente.Accounts.OAuth.ListConnections
  alias Tejente.Knowledge.Pending.Application.Sources
  alias Tejente.Shared.{Actor, Authorization}
  alias TejenteWeb.{ApiKeyProfiles, Composition, Directory}

  @doc "`{agents, available}` for `Tejente.Knowledge.Pending.Application.Today.run/3`."
  def of(%{assigns: %{current_actor: user, network: network, member: member}}) do
    {:ok, config, _status} = Composition.load_config(network)
    now = DateTime.utc_now()

    agents =
      for {id, name, held} <- keys(user, network, now) ++ connections(user, network) do
        actor = Actor.agent(id, user.id, held, network)

        %{
          key: name,
          key_id: id,
          permissions: sources(actor),
          deps:
            Composition.deps(network, config,
              caller: %{actor: member.id},
              acting: {member.id, actor}
            )
        }
      end

    offered = Directory.agents(network, [%{user_id: user.id}])
    {agents, Enum.map(Map.get(offered, user.id, []), & &1.id)}
  end

  defp sources(actor),
    do: for(s <- Sources.all(), Authorization.allowed?(actor, s.permission()), do: s.permission())

  # A full key follows its owner (AK1); the others never go above what their owner may do.
  defp keys(user, network, now) do
    {:ok, keys} = ListApiKeys.run(%{actor: user, network: network})

    for k <- keys, is_nil(k.revoked_at), alive?(k.expires_at, now) do
      {k.id, k.name, if(k.full, do: user.permissions, else: capped(k.permissions, user))}
    end
  end

  # The newest live connection of each client is the one its tokens act as.
  defp connections(user, network) do
    {:ok, connections} = ListConnections.run(%{user_id: user.id, network: network})

    for c <- connections |> Enum.reject(& &1.revoked_at) |> Enum.uniq_by(& &1.client_id) do
      held =
        if ApiKeyProfiles.full_scope?(c.scopes),
          do: user.permissions,
          else: capped(ApiKeyProfiles.for_scopes(c.scopes), user)

      {c.id, c.client_name <> " (OAuth)", held}
    end
  end

  defp capped(permissions, user), do: Enum.filter(permissions, &Authorization.allowed?(user, &1))

  defp alive?(nil, _now), do: true
  defp alive?(at, now), do: DateTime.compare(now, at) == :lt
end
