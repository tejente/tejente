defmodule TejenteWeb.NetworkWelcome do
  @moduledoc """
  The onboarding of a network (ON19–ON36), at the web edge: whether its administrator still goes to it, and
  where it ends. `networks` keeps the date and says who may read and write it.
  """
  use TejenteWeb, :verified_routes

  require Logger

  alias Tejente.Accounts.ApiKeys.Application.ListApiKeys
  alias Tejente.Accounts.OAuth.ListConnections
  alias Tejente.Networks.Settings.Application.{EndNetworkOnboarding, GetNetworkOnboarding}

  @doc "Whether the screen of a network must give way to its onboarding, from the assigns of `NetScope`."
  @spec pending?(map()) :: boolean()
  def pending?(%{admin: false}), do: false

  def pending?(%{current_actor: actor, network: network}),
    do: GetNetworkOnboarding.run(%{actor: actor, network: network}) == {:ok, %{pending: true}}

  @doc """
  Whether the person already has an agent in the network (ON42): a full key of theirs that has been used, or a
  connection by e-mail, still alive.
  """
  @spec agent?(map()) :: boolean()
  def agent?(%{current_actor: actor, network: network}) do
    now = DateTime.utc_now()
    {:ok, keys} = ListApiKeys.run(%{actor: actor, network: network})
    {:ok, connections} = ListConnections.run(%{user_id: actor.id, network: network})

    Enum.any?(keys, &(&1.full and &1.last_used_at != nil and alive?(&1, now))) or
      Enum.any?(connections, &is_nil(&1.revoked_at))
  end

  @doc "Whether a key is neither revoked nor expired."
  @spec alive?(map(), DateTime.t()) :: boolean()
  def alive?(key, now),
    do:
      is_nil(key.revoked_at) and
        (key.expires_at == nil or DateTime.compare(now, key.expires_at) == :lt)

  @doc """
  Ends the onboarding and answers where to go next: the network. The one place where it ends: who may not end
  it (no longer an administrator, a suspended network) goes there too, and a failure of the store is only
  logged, so the screen that asked keeps working.
  """
  @spec finish(Tejente.Shared.Actor.t(), String.t()) :: String.t()
  def finish(actor, network) do
    _ = EndNetworkOnboarding.run(%{actor: actor, network: network})
    ~p"/n/#{network}"
  rescue
    exception ->
      Logger.warning("could not end the onboarding: #{inspect(exception.__struct__)}")
      ~p"/n/#{network}"
  end
end
