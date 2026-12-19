defmodule TejenteWeb.Mcp.HandoffTest do
  # ADR-046 acceptance through MCP: one agent hands work to another without a messenger.
  use ExUnit.Case, async: false

  import TejenteWeb.Test.McpHelpers

  @all ~w(knowledge.handoff.read knowledge.handoff.write knowledge.claim.read)

  setup_all do
    real_connections()
    start_server()
  end

  setup %{port: port} do
    network = create_network(unique("hof"), areas())

    tokens = %{
      "muse" => member(network, "root", :person, ["role:partner"], @all),
      "ana" => member(network, "ana", :person, ["role:manager"], @all),
      "luis" => member(network, "luis", :person, [], @all),
      "blind" => member(network, "eva", :person, [], ["knowledge.claim.read"])
    }

    call = fn who, name, args -> call(port, Map.fetch!(tokens, who), network, name, args) end
    {:ok, call: call, port: port, network: network, tokens: tokens}
  end

  defp uuid, do: "req-" <> Base.encode16(:crypto.strong_rand_bytes(8))

  defp send_to(call, to, extra \\ %{}) do
    args = %{
      "action" => "send",
      "requestId" => uuid(),
      "to" => to,
      "area" => "projects",
      "text" => "Please review."
    }

    call.("muse", "handoff", Map.merge(args, extra))
  end

  test "sent, seen, taken and answered, and nobody else sees it", %{call: call} do
    assert %{error?: false, body: %{"handoffId" => id}} = send_to(call, "ana")

    assert %{body: %{"pendingHandoffs" => 1}} = call.("ana", "whoami", %{})

    assert %{body: %{"handoffs" => [%{"handoffId" => ^id, "from" => "root"} = got]}} =
             call.("ana", "handoff", %{"action" => "inbox", "pendingOnly" => true})

    assert got["instruction"] =~ "request"

    assert %{body: %{"status" => "acknowledged"}} =
             call.("ana", "handoff", %{
               "action" => "ack",
               "requestId" => uuid(),
               "handoffId" => id
             })

    assert %{error?: false} =
             call.("ana", "handoff", %{
               "action" => "reply",
               "requestId" => uuid(),
               "handoffId" => id,
               "text" => "Looks right."
             })

    assert %{body: %{"pendingHandoffs" => 1}} = call.("muse", "whoami", %{})

    assert %{body: %{"handoffs" => []}} = call.("luis", "handoff", %{"action" => "inbox"})

    assert %{body: %{"handoffs" => []}} =
             call.("luis", "handoff", %{"action" => "inbox", "handoffId" => id})
  end

  test "by role, and refused without an anchor or with an unknown agent", %{call: call} do
    assert %{error?: false} = send_to(call, "role:manager")
    assert %{body: %{"pendingHandoffs" => 1}} = call.("ana", "whoami", %{})

    assert %{error?: true, body: %{"error" => %{"code" => "anchor_required"}}} =
             call.("muse", "handoff", %{
               "action" => "send",
               "requestId" => uuid(),
               "to" => "ana",
               "text" => "hi"
             })

    assert %{error?: true, body: %{"error" => %{"code" => "unknown_agent"}}} =
             send_to(call, "ana", %{"agent" => "nope"})

    assert %{error?: true} = call.("blind", "handoff", %{"action" => "inbox"})
  end

  test "the recipient can follow it as an event", ctx do
    %{call: call, port: port, network: network, tokens: tokens} = ctx

    poll = fn who, cursor ->
      params = %{"name" => "knowledge.handoff", "arguments" => %{}, "cursor" => cursor}

      %{message: %{"result" => result}} =
        rpc(port, tokens[who], network, "events/poll", params, %{
          "mcp-name" => "knowledge.handoff"
        })

      result
    end

    %{"cursor" => ana} = poll.("ana", nil)
    %{"cursor" => luis} = poll.("luis", nil)
    send_to(call, "ana")

    assert %{"events" => [%{"data" => %{"type" => "HandoffSent"}}]} = poll.("ana", ana)
    assert %{"events" => []} = poll.("luis", luis)
  end

  defp ok!(%{error?: false, body: body}), do: body

  defp refused(%{error?: true, body: %{"error" => %{"code" => code, "message" => message}}}),
    do: {code, message}

  defp inbox(call, who, extra \\ %{}),
    do: ok!(call.(who, "handoff", Map.merge(%{"action" => "inbox"}, extra)))["handoffs"]

  defp act(call, who, action, id, extra \\ %{}) do
    args = %{"action" => action, "requestId" => uuid(), "handoffId" => id}
    call.(who, "handoff", Map.merge(args, extra))
  end

  defp work!(call) do
    ok!(
      call.("muse", "work", %{
        "action" => "create",
        "requestId" => uuid(),
        "area" => "projects",
        "title" => "Check the roof"
      })
    )["workId"]
  end

  describe "superseding (HO10..HO16, ADR-070)" do
    setup %{network: network, port: port, tokens: tokens} do
      writes = @all ++ ~w(knowledge.work.read knowledge.work.write)

      tokens =
        Map.put(tokens, "muse", member(network, "sim", :person, ["role:partner"], writes))

      call = fn who, name, args -> call(port, Map.fetch!(tokens, who), network, name, args) end
      {:ok, call: call, work: work!(call)}
    end

    defp about(call, work, extra \\ %{}) do
      args = %{
        "action" => "send",
        "requestId" => uuid(),
        "to" => "ana",
        "workId" => work,
        "text" => "Look at the roof."
      }

      call.("muse", "handoff", Map.merge(args, extra))
    end

    test "the recipient sees and counts only the last one; both keep the trace", ctx do
      %{call: call, work: work} = ctx
      old = ok!(about(call, work))["handoffId"]

      sent = ok!(about(call, work, %{"supersedes" => old, "text" => "Look at the gutter."}))
      new = sent["handoffId"]
      refute Map.has_key?(sent, "pendingOnSameAnchor")

      assert [%{"handoffId" => ^new, "supersedes" => ^old, "note" => note}] = inbox(call, "ana")
      assert note =~ old
      assert %{"pendingHandoffs" => 1} = ok!(call.("ana", "whoami", %{}))

      assert [%{"status" => "superseded", "supersededBy" => ^new}] =
               inbox(call, "ana", %{"handoffId" => old})

      assert [replaced] = Enum.filter(inbox(call, "muse"), &(&1["handoffId"] == old))
      assert %{"status" => "superseded", "supersededBy" => ^new} = replaced

      assert %{"entries" => entries} = ok!(call.("muse", "history", %{"id" => old}))
      assert Enum.map(entries, & &1["type"]) == ["HandoffSent", "HandoffSuperseded"]
      assert {"not_found", _} = refused(call.("luis", "history", %{"id" => old}))

      for {who, action, extra} <- [
            {"ana", "ack", %{}},
            {"ana", "reply", %{"text" => "Ok"}},
            {"muse", "reply", %{"text" => "Also"}}
          ] do
        assert {"conflict", message} = refused(act(call, who, action, old, extra))
        assert message =~ new
      end
    end

    test "history of a handoff needs knowledge.handoff.read", %{call: call, work: work} do
      # eva is a recipient, but her key only reads claims
      id = ok!(about(call, work, %{"to" => "eva"}))["handoffId"]

      assert {"not_found", denied} = refused(call.("blind", "history", %{"id" => id}))

      assert {"not_found", missing} =
               refused(call.("blind", "history", %{"id" => "handoff_nope"}))

      assert denied == String.replace(missing, "handoff_nope", id)
      assert %{"entries" => [_]} = ok!(call.("muse", "history", %{"id" => id}))
    end

    test "once acknowledged or answered, conflict and nothing is sent", %{call: call, work: work} do
      taken = ok!(about(call, work))["handoffId"]
      ok!(act(call, "ana", "ack", taken))
      assert {"conflict", _} = refused(about(call, work, %{"supersedes" => taken}))

      answered = ok!(about(call, work))["handoffId"]
      ok!(act(call, "ana", "reply", answered, %{"text" => "On it."}))
      assert {"conflict", _} = refused(about(call, work, %{"supersedes" => answered}))

      assert length(inbox(call, "muse")) == 2
    end

    test "another sender and the recipient get not_found; other recipient or anchor, conflict",
         %{call: call, work: work} do
      old = ok!(about(call, work))["handoffId"]
      before = inbox(call, "muse")

      for who <- ["luis", "ana"] do
        args = %{
          "action" => "send",
          "requestId" => uuid(),
          "to" => "ana",
          "workId" => work,
          "text" => "Mine now.",
          "supersedes" => old
        }

        assert {"not_found", _} = refused(call.(who, "handoff", args))
      end

      assert {"conflict", _} = refused(about(call, work, %{"supersedes" => old, "to" => "luis"}))

      assert {"conflict", _} =
               refused(about(call, work!(call), %{"supersedes" => old}))

      assert inbox(call, "muse") == before
    end

    test "without supersedes both go out and the answer warns", %{call: call, work: work} do
      first = ok!(about(call, work, %{"text" => "Roof.\nDetails below."}))
      assert Enum.sort(Map.keys(first)) == ["expiresAt", "handoffId"]

      second = ok!(about(call, work))
      id = first["handoffId"]

      assert [%{"handoffId" => ^id, "text" => "Roof.", "createdAt" => _}] =
               second["pendingOnSameAnchor"]

      assert second["hint"] =~ "supersedes"
      assert %{"pendingHandoffs" => 2} = ok!(call.("ana", "whoami", %{}))
    end

    test "the same requestId neither sends nor replaces twice", %{call: call, work: work} do
      old = ok!(about(call, work))["handoffId"]
      retry = %{"requestId" => uuid(), "supersedes" => old}

      assert ok!(about(call, work, retry)) == ok!(about(call, work, retry))
      assert length(inbox(call, "muse")) == 2
    end

    test "an acknowledgement at the same time: one of the two wins", %{call: call, work: work} do
      for _ <- 1..5 do
        old = ok!(about(call, work))["handoffId"]

        [ack, replace] =
          [
            fn -> act(call, "ana", "ack", old) end,
            fn -> about(call, work, %{"supersedes" => old}) end
          ]
          |> Enum.map(&Task.async/1)
          |> Task.await_many(30_000)

        assert Enum.count([ack, replace], & &1.error?) == 1
        assert {"conflict", _} = refused(Enum.find([ack, replace], & &1.error?))
      end
    end
  end
end
