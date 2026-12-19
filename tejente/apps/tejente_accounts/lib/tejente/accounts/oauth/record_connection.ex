defmodule Tejente.Accounts.OAuth.RecordConnection do
  @moduledoc """
  OA8: every connection that comes in is recorded: who, which client (as it called itself), which network,
  with which scopes and how it came in. `input`: `user_id`, `network`, `client_id`, `client_name`, `scopes`,
  and `via` (`"oauth"` by default). Returns `{:ok, %{id}}`.
  """
  use Tejente.Shared.UseCase

  @impl true
  def run(input, deps \\ deps()) do
    id = Ecto.UUID.generate()

    :ok =
      deps.repository.insert_connection(%{
        id: id,
        user_id: input[:user_id],
        network_id: input[:network],
        client_id: input[:client_id],
        client_name: String.slice(to_string(input[:client_name]), 0, 120),
        scopes: List.wrap(input[:scopes]),
        via: input[:via] || "oauth",
        inserted_at: deps.clock.utc_now()
      })

    {:ok, %{id: id}}
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.OAuth)
end
