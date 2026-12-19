defmodule Tejente.Accounts.Users.Application.GrantRoleByEmail do
  @moduledoc """
  AUTH3: grants a configured role to the user with that e-mail (for the operator, who knows the address and not
  the user id: `TejenteWeb.Release.make_instance_admin/1`). Same rules as `GrantRole`, which it delegates to: it needs
  `accounts.user.manage_roles` and a configured role.

  `input`: `actor`, `email`, `role`.
  """
  use Tejente.Shared.UseCase

  alias Tejente.Accounts.Shared.Domain.UserId
  alias Tejente.Accounts.Users.Application.GrantRole
  alias Tejente.Accounts.Users.Domain.{Email, User}

  @impl true
  def run(input, deps \\ deps()) do
    with {:ok, email} <- Email.new(input[:email]),
         %User{} = user <-
           deps.repository.search_by_email(email) || {:error, {:not_found, User, input[:email]}} do
      GrantRole.run(
        %{actor: input[:actor], user_id: UserId.value(user.id), role: input[:role]},
        deps
      )
    end
  end

  defp deps, do: Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.Users)
end
