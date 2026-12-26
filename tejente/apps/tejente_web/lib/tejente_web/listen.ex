defmodule TejenteWeb.Listen do
  @moduledoc """
  What a listener asks (MC17): did a handoff start waiting for this key since the listen began? It
  is the inbox of HO4 (agent aimed at, expiry, own messages, acknowledgements), read after checking
  again that the key or connection behind the token is alive (MC18).
  """
  alias Tejente.Accounts.ApiKeys.Application.CheckAgentKey
  alias Tejente.Accounts.OAuth.{CheckConnection, FindActorByToken}
  alias Tejente.Knowledge.Handoffs.Application.Inbox
  alias Tejente.Knowledge.Shared.Application.Permissions
  alias Tejente.Networks.Memberships.Application.ResolveMember
  alias Tejente.Shared.{Actor, Authorization}
  alias TejenteWeb.{ApiKeyProfiles, Composition}
  alias TejenteWeb.Mcp.Handoff
  alias TejenteWeb.OAuth.Pilot

  @read Permissions.fetch!("knowledge.handoff.read")

  @doc "`{:ok, received?}` for the claims of a verified token, or `:error` when it no longer stands."
  @spec received(map()) :: {:ok, boolean()} | :error
  def received(%{since: since} = claims) do
    # newest last message first, so the newest page holds whatever is newer than `since`
    with {:ok, %{handoffs: handoffs}} <- inbox(claims),
         do: {:ok, Enum.any?(handoffs, &newer?(&1, since))}
  end

  @doc "How many handoffs already wait for this key."
  @spec pending(map()) :: {:ok, non_neg_integer()} | :error
  def pending(claims) do
    with {:ok, %{total: total}} <- inbox(claims), do: {:ok, total}
  end

  defp inbox(%{network: network, user_id: user_id, key_id: key_id}) do
    with {:ok, member} <- ResolveMember.run(%{user_id: user_id, network: network}),
         {:ok, key} <- key(key_id, user_id, network),
         true <- Authorization.allowed?(key, @read),
         {:ok, config, _status} <- Composition.load_config(network),
         deps =
           Composition.deps(network, config,
             caller: Composition.caller(member, key),
             acting: {member.actor.id, key}
           ),
         {:ok, page} <- pending(deps, member.actor.id, key, network) do
      {:ok, page}
    else
      _ -> :error
    end
  end

  defp pending(deps, actor_id, key, network) do
    options = Handoff.options(%{assigns: %{actor: key, network: network}})
    Inbox.run(deps, actor_id, %{pending_only: true, limit: 50}, options)
  end

  defp newer?(handoff, since),
    do: DateTime.compare(List.last(handoff.messages).at, since) == :gt

  @doc """
  The actor a key or an OAuth connection is now, or `:error` when it no longer stands: what a signed token
  checks when it is used (the listen token, the link of a picture).
  """
  # The actor of a token is an API key or an OAuth connection: the id is of one of them.
  def key(key_id, user_id, network) do
    with :error <- api_key(key_id, user_id, network) do
      case connected(key_id, user_id, network, :token) do
        {:ok, %{id: ^key_id} = actor} -> {:ok, actor}
        _ -> :error
      end
    end
  end

  @doc """
  Like `key/3` for what outlives the token, a webhook (MC36). A connection stands while it is not revoked and
  its client has a token that works, also after a newer consent of the same client, and then it is what that
  client may do now. `:held` while the network accepts no OAuth: the connection is not revoked, but it cannot
  get in, so it is to be sent nothing. It writes nothing. A database that does not answer raises: that is not
  an `:error`.
  """
  def standing_key(key_id, user_id, network) do
    with :error <- api_key(key_id, user_id, network) do
      if Pilot.enabled?(network),
        do: standing_connection(key_id, user_id, network),
        else: held_connection(key_id, user_id, network)
    end
  end

  defp standing_connection(id, user_id, network) do
    with {:ok, actor} <- connected(id, user_id, network, :webhook) do
      if actor.id == id,
        do: {:ok, actor},
        else: connected(actor.id, user_id, network, :webhook)
    end
  end

  defp held_connection(id, user_id, network) do
    case CheckConnection.run(%{connection_id: id, user_id: user_id, network: network}) do
      {:ok, _} -> :held
      {:error, _} -> :error
    end
  end

  defp api_key(key_id, user_id, network) do
    input = %{actor: Actor.system(), key_id: key_id, owner_id: user_id, network: network}

    case CheckAgentKey.run(input) do
      {:ok, key} -> {:ok, key}
      {:error, _} -> :error
    end
  end

  # The actor of the client of the connection `id`, while `id` is not revoked. For a `:webhook` the client
  # must also have a live token, and the connection is not marked as used.
  defp connected(id, user_id, network, asked_by) do
    who = %{user_id: user_id, network: network}
    asked = Map.merge(who, %{connection_id: id, live_token: asked_by == :webhook})

    with {:ok, found} <- CheckConnection.run(asked),
         {:ok, actor} <-
           FindActorByToken.run(
             Map.merge(who, %{
               client_id: found.client_id,
               client_name: found.client_name,
               permissions: ApiKeyProfiles.for_scopes(found.scopes),
               full: ApiKeyProfiles.full_scope?(found.scopes),
               touch: asked_by == :token
             })
           ) do
      {:ok, actor}
    else
      _ -> :error
    end
  end
end
