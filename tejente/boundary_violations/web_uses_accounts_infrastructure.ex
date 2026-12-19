# target: apps/tejente_web/lib/tejente_web/reads_users_table.ex
# expect: forbidden reference to Tejente\.Accounts.Users.Infrastructure
defmodule TejenteWeb.ReadsUsersTable do
  # the web resolves actors through Accounts use cases, never through its repositories
  def user(id), do: Tejente.Accounts.Users.Infrastructure.Persistence.EctoUserRepository.search(id)
end
