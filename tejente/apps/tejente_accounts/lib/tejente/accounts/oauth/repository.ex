defmodule Tejente.Accounts.OAuth.Repository do
  @moduledoc "PINs and connections of the OAuth door (request 12)."

  @type pin :: %{
          id: String.t(),
          email: String.t(),
          user_id: String.t(),
          network_id: String.t(),
          client_name: String.t(),
          scopes: [String.t()],
          salt: binary(),
          pin_hash: binary(),
          attempts: non_neg_integer(),
          expires_at: DateTime.t()
        }

  @callback insert_pin(map()) :: :ok

  @doc "PINs asked for `email` (or from `ip_hash`) since `since`."
  @callback count_pins(:email | :ip_hash, String.t(), DateTime.t()) :: non_neg_integer()

  @doc """
  Takes one attempt from a PIN that can still be tried: not used, not expired, fewer than `max` attempts.
  Atomic, so concurrent guesses cannot exceed the limit. `:error` when it cannot be tried.
  """
  @callback claim_attempt(id :: String.t(), now :: DateTime.t(), max :: pos_integer()) ::
              {:ok, pin()} | :error

  @doc "Marks the PIN as used, once: `:error` when it already was."
  @callback mark_used(id :: String.t(), now :: DateTime.t()) :: :ok | :error

  @callback insert_connection(map()) :: :ok

  @doc "The live connection of this person, client and network, the newest, or nil. Revoked ones are not live."
  @callback active_connection(
              user_id :: String.t(),
              network :: String.t(),
              client_id :: String.t()
            ) ::
              %{id: String.t(), client_name: String.t(), scopes: [String.t()]} | nil

  @doc "Notes the connection was used."
  @callback touch_connection(id :: String.t(), now :: DateTime.t()) :: :ok

  @doc "The connections of a person in a network, newest first, revoked ones included."
  @callback list_connections(user_id :: String.t(), network :: String.t()) :: [map()]

  @doc "Every agent (client) of this person with a live connection, per network (AUTH15)."
  @callback live_agents(user_id :: String.t()) :: [
              %{network_id: String.t(), client_id: String.t()}
            ]

  @doc "The live (not revoked) connections of a network, whoever owns them, newest first, with their `user_id`."
  @callback list_network_connections(network :: String.t()) :: [map()]

  @doc "One connection by id inside a network (with `user_id` and `network_id`), or nil: another network's is not found."
  @callback get_network_connection(id :: String.t(), network :: String.t()) :: map() | nil

  @doc "One connection of this person, or nil (nobody else's is found)."
  @callback get_connection(id :: String.t(), user_id :: String.t()) :: map() | nil

  @doc "Revokes every live connection of this agent (client) of this person in the network: how many."
  @callback revoke_connections(
              user_id :: String.t(),
              network :: String.t(),
              client_id :: String.t(),
              now :: DateTime.t()
            ) :: non_neg_integer()
end
