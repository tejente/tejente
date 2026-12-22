ExUnit.start(exclude: [:outbox_e2e] ++ Tejente.Knowledge.Test.S3Server.excluded())

for repo <- TejenteWeb.Test.repos() do
  Ecto.Adapters.SQL.Sandbox.mode(repo, :manual)
end
