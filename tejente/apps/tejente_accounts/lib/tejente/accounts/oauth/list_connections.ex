defmodule Tejente.Accounts.OAuth.ListConnections do
  @moduledoc """
  OA8: the agents a person has connected to a network, newest first, revoked ones included. `input`: `user_id`
  (the person asking: only their own are ever listed) and `network`.
  """
  use Tejente.Shared.UseCase

  @impl true
  def run(input, deps \\ deps()) do
    {:ok, deps.repository.list_connections(input[:user_id], input[:network])}
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.OAuth)
end
