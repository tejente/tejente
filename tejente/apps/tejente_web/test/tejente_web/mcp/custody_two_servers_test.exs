defmodule TejenteWeb.Mcp.CustodyTwoServersTest do
  # CU31, CU32 against the real S3 server of the tests (CI).
  use ExUnit.Case, async: false
  alias Tejente.Knowledge.Test.S3Server

  # before the tests the helper defines, or they are not tagged
  @moduletag :s3
  @moduletag timeout: 180_000

  use TejenteWeb.Test.TwoServers

  defp store, do: S3Server.ready!(S3Server.config())
end

defmodule TejenteWeb.Mcp.CustodyTwoServersStubTest do
  # The same over the stub, so it also runs where there is no S3 server. It proves nothing of the
  # compatibility with a real one, which is the module above.
  use ExUnit.Case, async: false
  alias Tejente.Knowledge.Test.S3Stub
  alias TejenteWeb.Test.TwoServers

  @moduletag timeout: 180_000

  use TejenteWeb.Test.TwoServers

  defp store do
    stub = S3Stub.start()
    Process.put(:stub, stub)
    stub.config
  end

  test "AD9 CU31 an S3 that fails is a refusal to try again, and no part received is lost", w do
    TwoServers.failing(w, &S3Stub.fail(Process.get(:stub), &1))
  end
end
