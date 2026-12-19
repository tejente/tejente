defmodule TejenteWeb.RealConnectionsTest do
  use ExUnit.Case, async: true

  # With real connections (`Sandbox.mode(repo, :auto)`) a process keeps the connection it first used for as
  # long as it lives, a server process across the requests of a kept-alive client. The default
  # `:ownership_timeout` (120 s) then kills it in the middle of whatever it is doing: the request in course
  # fails with `DBConnection.ConnectionError`, or with `{:error, :rollback}` if the statements had all run.
  test "no test repo takes a connection back from a process that is still using it" do
    for repo <- TejenteWeb.Test.repos() do
      assert repo.config()[:ownership_timeout] == :infinity, inspect(repo)
    end
  end
end
