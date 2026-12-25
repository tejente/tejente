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
      case connected(key_id, user_id, network, true) do
        {:ok, %{id: ^key_id} = actor} -> {:ok, actor}
        _ -> :error
      end
    end
  end

  @doc """
  Like `key/3` for what outlives the token, a webhook (MC36): a connection stands until it is revoked, also
  after a newer consent of the same client, and then it is what that client may do now. It writes nothing.
  A database that does not answer raises: that is not an `:error`.
  """
  def standing_key(key_id, user_id, network) do
    with :error <- api_key(key_id, user_id, network),
         {:ok, actor} <- connected(key_id, user_id, network, false) do
      if actor.id == key_id,
        do: {:ok, actor},
        else: connected(actor.id, user_id, network, false)
    end
  end

  defp api_key(key_id, user_id, network) do
    input = %{actor: Actor.system(), key_id: key_id, owner_id: user_id, network: network}

    case CheckAgentKey.run(input) do
      {:ok, key} -> {:ok, key}
      {:error, _} -> :error
    end
  end

  # the actor of the client of the connection `id`, while `id` is not revoked
  defp connected(id, user_id, network, touch?) do
    who = %{user_id: user_id, network: network}

    with {:ok, found} <- CheckConnection.run(Map.put(who, :connection_id, id)),
         {:ok, actor} <-
           FindActorByToken.run(
             Map.merge(who, %{
               client_id: found.client_id,
               client_name: found.client_name,
               permissions: ApiKeyProfiles.for_scopes(found.scopes),
               full: ApiKeyProfiles.full_scope?(found.scopes),
               touch: touch?
             })
           ) do
      {:ok, actor}
    else
      _ -> :error
    end
  end
end
