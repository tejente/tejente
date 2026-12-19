defmodule TejenteWeb.AgentsAdmin do
  @moduledoc """
  AG1..AG5: what the admin of a network does about the agents of that network (API keys and OAuth connections),
  composed where the contexts meet. `networks` says (from the membership, on this call) whether the caller
  administers the network and what each member is called; `accounts` lists and revokes. The admin acts with a
  small actor built here that holds only the two `manage_network` permissions of `accounts`, as `AccountsAdmin`
  and `RolesAdmin` do; no key and no role carries them.

  A row never holds a secret, a hash or a token: a key shows its public prefix, a connection its client name.

  Every revocation is written in the admin log of the network (ADR-078). `accounts` never asks who is who in
  a network, so this gives it the actor ids (`names/2`), read before anybody is removed.

  `remove_member/4` is the one way a member is removed (web and MCP, MB9): the membership goes and then every
  key and connection that person had **in this network** is revoked; those of other networks stay.
  `reason` goes to the admin log.
  """
  alias Tejente.Accounts.ApiKeys.Application.{ListNetworkApiKeys, RevokeNetworkApiKey}
  alias Tejente.Accounts.OAuth.{ListNetworkConnections, RevokeNetworkConnection}
  alias Tejente.Networks.Memberships.Application.{AccountAdminRole, RemoveMember}
  alias Tejente.Shared.Actor
  alias TejenteWeb.{ApiKeyProfiles, Directory}

  @permissions ~w(accounts.api_key.manage_network accounts.connection.manage_network)

  @doc """
  The live agents of `network`, newest first: `%{kind: :key | :connection, id, owner_id, actor_id, owner, name,
  profile, inserted_at, expires_at, last_used_at, prefix}`. `actor_id` and `owner` are the id and the name in the
  network, nil when the owner is no longer a member.
  """
  @spec list(Actor.t(), String.t()) :: {:ok, [map()]} | {:error, term()}
  def list(%Actor{} = actor, network) do
    with {:ok, acting} <- acting(actor, network),
         {:ok, members} <- Directory.members(actor, network),
         {:ok, rows} <- rows(acting, network, Map.new(members, &{&1.user_id, &1})) do
      {:ok, Enum.sort_by(rows, & &1.inserted_at, {:desc, DateTime})}
    end
  end

  @doc """
  Removes the member `actor_id` (`RemoveMember`, with all its rules) and revokes the keys and connections of
  that person in `network`. The admin is checked and the account found **before** the removal, so that an admin
  who removes themselves can still finish.
  """
  @spec remove_member(Actor.t(), String.t(), String.t(), String.t() | nil) ::
          :ok | {:error, term()}
  def remove_member(%Actor{} = actor, network, actor_id, reason \\ nil) do
    with {:ok, acting} <- acting(actor, network),
         {:ok, members} <- Directory.members(actor, network),
         %{user_id: user_id} <-
           Enum.find(members, &(&1.actor_id == actor_id)) ||
             {:error, {:not_found, :member, actor_id}},
         :ok <-
           RemoveMember.run(%{actor: actor, network: network, actor_id: actor_id, reason: reason}) do
      revoke_all_of(acting, network, user_id, %{names: names_of(members), reason: reason})
    end
  end

  @doc """
  Revokes every key and connection `user_id` has in `network`, and only there. `on` is the actor id the admin
  log names that person by, when they are not a member.
  """
  @spec revoke_of(Actor.t(), String.t(), String.t(), String.t() | nil) :: :ok | {:error, term()}
  def revoke_of(%Actor{} = actor, network, user_id, on \\ nil) do
    with {:ok, acting} <- acting(actor, network) do
      revoke_all_of(acting, network, user_id, %{names: names(actor, network), on: on})
    end
  end

  @doc "The actor id of each member of `network` by user id, for the admin log."
  @spec names(Actor.t(), String.t()) :: %{String.t() => String.t()}
  def names(%Actor{} = actor, network) do
    case Directory.members(actor, network) do
      {:ok, members} -> names_of(members)
      {:error, _} -> %{}
    end
  end

  defp names_of(members), do: Map.new(members, &{&1.user_id, &1.actor_id})

  defp revoke_all_of(acting, network, user_id, log) do
    with {:ok, rows} <- rows(acting, network, %{}) do
      rows
      |> Enum.filter(&(&1.owner_id == user_id))
      |> Enum.reduce_while(:ok, fn row, :ok -> revoke_row(row, acting, network, log) end)
    end
  end

  defp revoke_row(row, acting, network, log) do
    input = %{actor: acting, network: network, id: row.id, log: log}

    case revoke_agent(Atom.to_string(row.kind), input) do
      :ok -> {:cont, :ok}
      error -> {:halt, error}
    end
  end

  defp rows(acting, network, owners) do
    with {:ok, keys} <- ListNetworkApiKeys.run(%{actor: acting, network: network}),
         {:ok, connections} <- ListNetworkConnections.run(%{actor: acting, network: network}) do
      {:ok,
       Enum.map(keys, &key_row(&1, owners)) ++ Enum.map(connections, &connection_row(&1, owners))}
    end
  end

  @doc "Revokes one agent of `network`. `kind` is the word `key` or `connection`; `reason` goes to the log."
  @spec revoke(Actor.t(), String.t(), String.t(), String.t(), String.t() | nil) ::
          :ok | {:error, term()}
  def revoke(%Actor{} = actor, network, kind, id, reason \\ nil) do
    with {:ok, acting} <- acting(actor, network) do
      log = %{names: names(actor, network), reason: reason}
      revoke_agent(kind, %{actor: acting, network: network, id: id, log: log})
    end
  end

  defp revoke_agent("key", input), do: RevokeNetworkApiKey.run(input)

  defp revoke_agent("connection", input) do
    with {:ok, _} <- RevokeNetworkConnection.run(input), do: :ok
  end

  defp revoke_agent(_kind, _input), do: {:error, :not_found}

  # The membership flag is read here, on every call: a demoted admin gets nothing.
  defp acting(actor, network) do
    with {:ok, _role} <- AccountAdminRole.run(%{actor: actor, network: network}),
         do: {:ok, Actor.user(Actor.principal_id(actor), @permissions)}
  end

  defp key_row(key, owners) do
    %{
      kind: :key,
      id: key.id,
      owner_id: key.owner_id,
      actor_id: owners[key.owner_id][:actor_id],
      owner: owners[key.owner_id][:name],
      name: key.name,
      prefix: key.prefix,
      profile: ApiKeyProfiles.label(key.permissions, key.full),
      inserted_at: key.inserted_at,
      expires_at: key.expires_at,
      last_used_at: key.last_used_at
    }
  end

  defp connection_row(connection, owners) do
    %{
      kind: :connection,
      id: connection.id,
      owner_id: connection.user_id,
      actor_id: owners[connection.user_id][:actor_id],
      owner: owners[connection.user_id][:name],
      name: connection.client_name,
      prefix: nil,
      profile: ApiKeyProfiles.scopes_label(connection.scopes),
      inserted_at: connection.inserted_at,
      expires_at: nil,
      last_used_at: connection.last_used_at
    }
  end
end
