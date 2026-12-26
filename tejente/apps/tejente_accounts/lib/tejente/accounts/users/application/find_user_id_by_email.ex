defmodule Tejente.Accounts.Users.Application.FindUserIdByEmail do
  @moduledoc """
  AUTH3: the instance admin finds the id of an account by its e-mail, to give it a place in a network
  (`accounts.user.find`, held only by the instance admin role). Returns the id and nothing else of the account.
  Not available to anybody else, so addresses cannot be probed from the web. The web also asks as the system to
  choose the mail of a message to an account (ML8), and shows nothing of the answer.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Accounts.Shared.Domain.UserId
  alias Tejente.Accounts.Users.Application.Permissions
  alias Tejente.Accounts.Users.Domain.{Email, User}

  @permission Permissions.fetch!("accounts.user.find")

  @impl true
  def run(input, deps \\ deps()) do
    with :ok <- Tejente.Shared.Authorization.authorize(input[:actor], @permission),
         {:ok, email} <- Email.new(String.trim(input[:email] || "")),
         %User{} = user <-
           deps.repository.search_by_email(email) || {:error, {:not_found, User, input[:email]}} do
      {:ok, UserId.value(user.id)}
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.Users)
end
