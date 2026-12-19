# Development admin (run by `mix ecto.setup` in apps/tejente_accounts). Idempotent.
# Override with ADMIN_EMAIL / ADMIN_PASSWORD; never use these defaults outside dev.
alias Tejente.Accounts.Users.Application.{GrantRole, RegisterUser}

id = "00000000-0000-4000-8000-0000000000a1"
email = System.get_env("ADMIN_EMAIL", "admin@example.com")
password = System.get_env("ADMIN_PASSWORD", "dev-only-admin-password")

case RegisterUser.run(%{id: id, email: email, password: password}) do
  :ok -> IO.puts("admin registered: #{email}")
  {:error, {:email_taken, _}} -> IO.puts("admin already exists: #{email}")
end

:ok = GrantRole.run(%{user_id: id, role: "admin", actor: Tejente.Shared.Actor.system()})
