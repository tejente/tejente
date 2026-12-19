defmodule TejenteWeb.Mcp.WhoamiBuildTest do
  # SPRINT-047: the MCP `whoami` response carries the release metadata: version, build number and
  # commit from the injected metadata, and the plain version when there is no build information.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  alias TejenteWeb.BuildInfo

  @commit "0123456789abcdef0123456789abcdef01234567"

  setup_all do
    real_connections()
    start_server()
  end

  setup %{port: port} do
    previous = Application.get_env(:tejente_web, :build)
    on_exit(fn -> restore(previous) end)
    network = create_network(unique("ver"))
    token = member(network, "ana", :person, [], ["knowledge.claim.read"])
    %{port: port, network: network, token: token}
  end

  defp restore(nil), do: Application.delete_env(:tejente_web, :build)
  defp restore(value), do: Application.put_env(:tejente_web, :build, value)

  test "whoami shows version, build number and commit of the running build", ctx do
    Application.put_env(:tejente_web, :build, build_number: "123", commit: @commit)

    assert %{error?: false, body: who} = call(ctx.port, ctx.token, ctx.network, "whoami", %{})

    assert %{
             "version" => version,
             "buildNumber" => "123",
             "commit" => @commit,
             "full" => full
           } = who["build"]

    assert version == BuildInfo.version()
    assert full == version <> "+build.123"
  end

  test "whoami falls back to the plain version when there is no build information", ctx do
    Application.delete_env(:tejente_web, :build)

    assert %{error?: false, body: who} = call(ctx.port, ctx.token, ctx.network, "whoami", %{})

    assert %{"version" => version, "buildNumber" => nil, "commit" => nil, "full" => full} =
             who["build"]

    assert version == BuildInfo.version()
    assert full == version
  end
end
