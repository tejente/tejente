defmodule Tejente.Networks.Memberships.Domain.MembershipRepository do
  @moduledoc "Port for memberships: one per (user, network) and one per (network, actor id)."
  alias Tejente.Networks.Memberships.Domain.Membership

  @callback save(Membership.t()) :: :ok | {:error, term()}
  @callback search(user_id :: String.t(), network_id :: String.t()) :: Membership.t() | nil
  @callback search_actor(network_id :: String.t(), actor_id :: String.t()) :: Membership.t() | nil
  @callback list(network_id :: String.t()) :: [Membership.t()]
  @callback delete_all(network_id :: String.t()) :: :ok
  @doc "The ids of the networks where some member is administrator, of every network, in one read."
  @callback networks_with_admin() :: [String.t()]
  @callback list_for_user(user_id :: String.t()) :: [Membership.t()]

  @doc "Changes kind, roles and admin of the membership of `{network_id, user_id}`."
  @callback update(Membership.t()) :: :ok | {:error, :not_found}

  @doc "The memberships of a network with their rows locked until the transaction ends (admin changes)."
  @callback list_locked(network_id :: String.t()) :: [Membership.t()]

  @doc "Changes only the wake preference of the membership (MC19)."
  @callback set_wake(network_id :: String.t(), user_id :: String.t(), boolean()) ::
              :ok | {:error, :not_found}

  @doc "Removes the membership of `{network_id, user_id}`."
  @callback delete(network_id :: String.t(), user_id :: String.t()) :: :ok | {:error, :not_found}

  @doc "An actor name that left the network: never usable again there (history and events point at it)."
  @callback reserve_actor(network_id :: String.t(), actor_id :: String.t()) :: :ok
  @callback actor_reserved?(network_id :: String.t(), actor_id :: String.t()) :: boolean()

  # -- members of an imported network who wait to be invited (ADR-158) -------
  @doc "By actor id: `%{actor_id, name, kind, roles, admin, email, role_until, role_reason}`."
  @callback awaiting(network_id :: String.t()) :: [map()]
  @doc "Removes one from those who wait (they joined)."
  @callback remove_awaiting(network_id :: String.t(), actor_id :: String.t()) :: :ok

  @doc "Corrects the e-mail of one who waits, before inviting them."
  @callback update_awaiting_email(network_id :: String.t(), actor_id :: String.t(), String.t()) ::
              :ok

  # -- assignment history (SPRINT-030, ADR-066) ---------------------------------
  @doc """
  Keeps one assignment change (granted, revoked or expired) with who, when, why and until when. A repeated
  `request_id` is `{:error, :duplicate_request}`.
  """
  @callback record_assignment(entry :: map()) :: :ok | {:error, :duplicate_request}
  @callback assignment_request(network_id :: String.t(), request_id :: String.t()) :: map() | nil
  @doc "The assignment history of a network, newest first, filtered by `:actor_id` and `:role_id`, up to `:limit`."
  @callback assignment_history(network_id :: String.t(), filters :: keyword()) :: [map()]
end
