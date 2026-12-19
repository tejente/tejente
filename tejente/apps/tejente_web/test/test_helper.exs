ExUnit.start(exclude: [:outbox_e2e])

for repo <- TejenteWeb.Test.repos() do
  Ecto.Adapters.SQL.Sandbox.mode(repo, :manual)
end
