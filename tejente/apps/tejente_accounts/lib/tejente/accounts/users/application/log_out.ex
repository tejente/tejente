defmodule Tejente.Accounts.Users.Application.LogOut do
  @moduledoc "AUTH2: deletes the session of a token (unknown tokens are fine)."
  use Tejente.Shared.UseCase

  alias Tejente.Accounts.Users.Domain.SessionToken

  @impl true
  def run(input, deps \\ deps()) do
    case SessionToken.hash(input[:token]) do
      {:ok, hash} -> deps.session_tokens.delete(hash)
      :error -> :ok
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.Users)
end
