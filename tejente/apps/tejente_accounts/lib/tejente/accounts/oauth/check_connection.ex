defmodule Tejente.Accounts.OAuth.CheckConnection do
  @moduledoc """
  MC18: whether an OAuth agent is still connected, asked by the id of its connection (which is the
  id of its actor). `input`: `connection_id`, `user_id`, `network`. Returns the connection, so the
  caller can rebuild the actor with `FindActorByToken`; a revoked, unknown or foreign one is
  `:invalid_token`.

  With `live_token: true` it is `:invalid_token` too when the client has no token left that works: what
  outlives the token it was made with, a webhook (MC36), asks for that. The connection has no expiry of its own.
  """
  use Tejente.Shared.UseCase

  @impl true
  def run(input, deps \\ deps()) do
    network = input[:network]

    with {:ok, id} <- Ecto.UUID.cast(input[:connection_id]),
         {:ok, user_id} <- Ecto.UUID.cast(input[:user_id]),
         %{network_id: ^network, revoked_at: nil} = connection <-
           deps.repository.get_connection(id, user_id),
         true <- input[:live_token] != true or live_token?(deps, connection, user_id) do
      {:ok, Map.take(connection, [:client_id, :client_name, :scopes])}
    else
      _ -> {:error, :invalid_token}
    end
  end

  defp live_token?(deps, connection, user_id),
    do:
      deps.tokens.live?(
        connection.client_id,
        user_id,
        connection.network_id,
        deps.clock.utc_now()
      )

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.OAuth)
end
