defmodule TejenteWeb.Mcp.ListenToolTest do
  # The `listen` tool (MC15, MC16) and the script it hands out, run for real against the server.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  alias TejenteWeb.{ListenToken, PubSubRelay}

  @all ~w(knowledge.handoff.read knowledge.handoff.write knowledge.claim.read)
  @script Path.expand("../../../priv/listen/listen.py", __DIR__)
  @python System.find_executable("python3")

  setup_all do
    real_connections()
    previous = Application.get_env(:tejente_web, :listen)
    Application.put_env(:tejente_web, :listen, wait_ms: 1_500, recheck_ms: 10_000)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:tejente_web, :listen, previous),
        else: Application.delete_env(:tejente_web, :listen)
    end)

    start_server()
  end

  setup %{port: port} do
    network = create_network(unique("lt"), areas())
    ana = member(network, "ana", :person, ["role:manager"], @all)
    bob = member(network, "bob", :person, [], @all)
    blind = member(network, "eva", :person, [], ["knowledge.claim.read"])
    {:ok, network: network, ana: ana, bob: bob, blind: blind}
  end

  defp tool(ctx, token, args), do: call(ctx.port, token, ctx.network, "listen", args)

  defp send_to_ana(ctx, sender \\ nil) do
    %{error?: false} =
      call(ctx.port, sender || ctx.bob, ctx.network, "handoff", %{
        "action" => "send",
        "requestId" => unique("request"),
        "to" => "ana",
        "area" => "projects",
        "text" => "Please review."
      })

    PubSubRelay.network_changed(ctx.network)
  end

  defp started(ctx, args \\ %{}) do
    %{error?: false, body: body} = tool(ctx, ctx.ana, Map.put(args, "action", "start"))
    body
  end

  defp local_url(ctx), do: "http://127.0.0.1:#{ctx.port}/n/#{ctx.network}/listen"

  test "MC15 install gives the script and steps that ask the person first", ctx do
    assert %{error?: false, body: body} = tool(ctx, ctx.ana, %{"action" => "install"})

    assert body["script"] == File.read!(@script)
    assert body["path"] == "~/.tejente/listen.py"
    assert Enum.join(body["steps"], " ") =~ "Ask the person"
    assert body["permissionRule"] == "Bash(python3 ~/.tejente/listen.py:*)"
    assert body["claudeMd"] =~ "listen start"

    assert %{body: other} = tool(ctx, ctx.ana, %{"action" => "install", "client" => "other"})
    refute Map.has_key?(other, "permissionRule")
  end

  test "MC16 start gives a token, what already waits and the command", ctx do
    send_to_ana(ctx)
    body = started(ctx, %{"minutes" => 5})

    assert body["pending"] == 1
    assert body["url"] =~ "/n/#{ctx.network}/listen"
    assert body["command"] == "python3 ~/.tejente/listen.py #{body["url"]} #{body["token"]} 300"
    assert {:ok, claims} = ListenToken.verify(body["token"])
    assert claims.network == ctx.network
    assert_in_delta DateTime.diff(claims.expires_at, DateTime.utc_now()), 300, 5
  end

  test "PG5 MC16 start counts all that waits, past one page of the inbox", ctx do
    # a sender may write 30 an hour, so two of them
    cai = member(ctx.network, "cai", :person, [], @all)
    for _ <- 1..30, do: send_to_ana(ctx)
    for _ <- 1..21, do: send_to_ana(ctx, cai)

    assert started(ctx)["pending"] == 51
  end

  test "MC16 without the permission to read handoffs, or for too long, it is refused", ctx do
    assert %{error?: true, body: %{"error" => %{"code" => "forbidden"}}} =
             tool(ctx, ctx.blind, %{"action" => "start"})

    assert %{error?: true, body: %{"error" => %{"code" => "invalid_input"}}} =
             tool(ctx, ctx.ana, %{"action" => "start", "minutes" => 61})
  end

  test "MC19 whoami suggests the listener only to who asked for it", ctx do
    assert %{body: body} = call(ctx.port, ctx.ana, ctx.network, "whoami", %{})
    refute Map.has_key?(body, "listen")

    wake(ctx.network, "ana")

    assert %{body: %{"listen" => %{"enabled" => true, "suggestion" => text}}} =
             call(ctx.port, ctx.ana, ctx.network, "whoami", %{})

    assert text =~ "listen start"
    assert text =~ "If your user's instructions allow it"

    wake(ctx.network, "eva")
    assert %{body: body} = call(ctx.port, ctx.blind, ctx.network, "whoami", %{})
    refute Map.has_key?(body, "listen")
  end

  defp wake(network, actor_id) do
    user_id = user_id_of(network, actor_id)
    actor = Tejente.Shared.Actor.user(user_id, ["networks.member.wake"])

    :ok =
      Tejente.Networks.Memberships.Application.SetWakePreference.run(%{
        actor: actor,
        network: network,
        wake: true
      })
  end

  if @python do
    defp run(url, token, seconds),
      do: System.cmd(@python, ["-I", @script, url, token, to_string(seconds)])

    test "MC16 the script ends when a handoff arrives", ctx do
      %{"token" => token} = started(ctx)
      listener = Task.async(fn -> run(local_url(ctx), token, 30) end)
      Process.sleep(500)
      send_to_ana(ctx)

      assert Task.await(listener, 20_000) == {"HANDOFF RECEIVED\n", 0}
    end

    test "MC16 the script ends at its deadline, or when its token no longer stands", ctx do
      %{"token" => token} = started(ctx)

      assert run(local_url(ctx), token, 1) == {"NOTHING RECEIVED\n", 0}
      assert run(local_url(ctx), "nonsense", 30) == {"LISTEN ENDED: 401\n", 1}
    end
  end
end
