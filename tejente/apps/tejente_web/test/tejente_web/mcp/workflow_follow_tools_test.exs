defmodule TejenteWeb.Mcp.WorkflowFollowToolsTest do
  # SPRINT-125 (WF39–WF48, ADR-125) over MCP and through the real mail adapter, whose posts reach the test,
  # in a network of simulation this test creates. No mail leaves the machine.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog
  import TejenteWeb.Test.McpHelpers
  import TejenteWeb.Test.NetworkMailHelpers

  alias Tejente.Accounts.Users.Application.FindEmails
  alias Tejente.Knowledge.Follows.Application.SendMails
  alias Tejente.Knowledge.Infrastructure.Scheduler
  alias Tejente.Networks.Memberships.Application.RevokeRole
  alias Tejente.Shared.Actor
  alias TejenteWeb.{Composition, Mail}
  alias TejenteWeb.Mail.WorkflowMail

  @areas for id <- ~w(offers drafts),
             do: %{"id" => id, "owner" => "role:partner", "policy" => %{"level" => "open"}}

  setup_all do
    real_connections()
    start_server()
  end

  setup %{port: port} do
    restore_mail()
    instance_mail()
    network = create_network(unique("follow"), @areas)

    tokens = %{
      "marta" => member(network, "marta", :person, ["role:partner"]),
      "pedro" => member(network, "pedro", :person, ["role:employee"]),
      "old" => member(network, "old", :person, ["role:employee"], ["knowledge.workflow.read"])
    }

    tool = fn who, args ->
      call(port, Map.fetch!(tokens, who), network, "workflow", args)
    end

    decide = fn args -> call(port, tokens["marta"], network, "decide", args) end

    work = fn who, args -> call(port, Map.fetch!(tokens, who), network, "work", args) end
    workflow!(tool, decide)
    {:ok, tool: tool, work: work, network: network, port: port}
  end

  defp workflow!(tool, decide) do
    phases = [
      %{
        "name" => "Análisis",
        "responsible" => %{"person" => "marta"},
        "closes" => "c",
        "workTitle" => "Analyse {case}",
        "workDescription" => "SECRET DESCRIPTION",
        "next" => "Implementación"
      },
      %{
        "name" => "Implementación",
        "responsible" => %{"person" => "marta"},
        "closes" => "c",
        "workTitle" => "Build {case}",
        "blockedExit" => "Análisis"
      }
    ]

    created =
      ok(
        tool.("marta", %{
          "action" => "create",
          "requestId" => unique("w"),
          "area" => "offers",
          "name" => "Proposals",
          "phases" => phases
        })
      )

    ok(
      decide.(%{
        "requestId" => unique("d"),
        "ids" => [created["versionId"]],
        "action" => "approve"
      })
    )
  end

  defp ok(result) do
    assert %{error?: false, body: body} = result
    body
  end

  defp refused(result) do
    assert %{error?: true, body: %{"error" => error}} = result
    error
  end

  defp subscribe(tool, who, events, extra \\ %{}) do
    tool.(
      who,
      Map.merge(
        %{
          "action" => "subscribe",
          "requestId" => unique("s"),
          "area" => "offers",
          "events" => Enum.map(events, &if(is_binary(&1), do: %{"event" => &1}, else: &1))
        },
        extra
      )
    )
  end

  defp start(tool, name \\ "Acme") do
    ok(
      tool.("marta", %{
        "action" => "case-start",
        "requestId" => unique("c"),
        "area" => "offers",
        "name" => name
      })
    )
  end

  defp send_mails(network), do: SendMails.run(Composition.scheduled_deps(network))

  defp email(network, actor_id) do
    user_id = user_id_of(network, actor_id)
    {:ok, emails} = FindEmails.run(%{actor: Actor.system(), user_ids: [user_id]})
    emails[user_id]
  end

  defp revoke_role(network, actor_id, role) do
    admin = TejenteWeb.Test.AuthHelpers.create_user()
    add_member(network, admin, "root", [], true)

    {:ok, _} =
      RevokeRole.run(%{
        actor: admin.actor,
        network: network,
        actor_id: actor_id,
        roles: [role],
        request_id: unique("r")
      })
  end

  defp mail do
    assert_receive {:instance_mail, body}
    body
  end

  test "WF39 the four actions, always for the person of the key", %{tool: tool} do
    subscribed =
      ok(
        subscribe(tool, "marta", [
          %{"event" => "case.advanced", "phases" => ["implementacion"]}
        ])
      )

    assert %{"subscriptionId" => id, "workflow" => "Proposals", "mail" => true} = subscribed

    assert [%{"event" => "case.advanced", "phases" => ["Implementación"]}] =
             subscribed["events"]

    assert %{"subscriptions" => [%{"subscriptionId" => ^id}]} =
             ok(tool.("marta", %{"action" => "subscriptions"}))

    assert %{"subscriptions" => []} = ok(tool.("pedro", %{"action" => "subscriptions"}))

    for args <- [
          %{"action" => "subscription", "id" => id},
          %{
            "action" => "subscription",
            "id" => id,
            "requestId" => unique("r"),
            "events" => [%{"event" => "case.started"}]
          },
          %{"action" => "unsubscribe", "id" => id, "requestId" => unique("u")}
        ] do
      assert %{"code" => "not_found"} = refused(tool.("pedro", args)), args["action"]
    end

    assert %{"events" => [%{"event" => "case.blocked"}]} =
             ok(
               tool.("marta", %{
                 "action" => "subscription",
                 "id" => id,
                 "requestId" => unique("r"),
                 "events" => [%{"event" => "case.blocked"}]
               })
             )

    assert %{"removed" => true} =
             ok(
               tool.("marta", %{
                 "action" => "unsubscribe",
                 "id" => id,
                 "requestId" => unique("u")
               })
             )

    assert %{"subscriptions" => []} = ok(tool.("marta", %{"action" => "subscriptions"}))
  end

  test "WF39 what is wrong is named, and the permissions are needed", %{tool: tool} do
    unknown = refused(subscribe(tool, "marta", ["case.exploded"]))
    assert unknown["message"] =~ "case.exploded"
    assert unknown["message"] =~ "work.overdue"

    assert refused(subscribe(tool, "marta", [%{"event" => "case.advanced", "phases" => ["X9"]}]))[
             "message"
           ] =~ "X9"

    assert refused(
             subscribe(tool, "marta", [%{"event" => "workflow.approved", "phases" => ["x"]}])
           )["message"] =~ "workflow.approved takes no phases"

    assert refused(tool.("marta", %{"action" => "subscribe", "requestId" => unique("s")}))[
             "message"
           ] =~ "events"

    assert refused(
             tool.("marta", %{
               "action" => "subscription",
               "id" => "wfsub_x",
               "events" => [%{"event" => "case.started"}]
             })
           )["message"] =~ "requestId"

    assert %{"code" => "forbidden"} = refused(subscribe(tool, "old", ["case.started"]))
    assert %{"code" => "forbidden"} = refused(tool.("old", %{"action" => "subscriptions"}))
  end

  test "WF45 the mail says what happened, who, why and how to stop it, and no description", %{
    tool: tool,
    work: work,
    network: network
  } do
    %{"subscriptionId" => id} = ok(subscribe(tool, "marta", ["case.blocked", "case.advanced"]))
    %{"caseId" => case_id, "workId" => analyse} = start(tool, "Acme <b>")

    closed =
      ok(
        work.("marta", %{
          "action" => "close",
          "requestId" => unique("x"),
          "id" => analyse,
          "outcome" => "done",
          "reason" => "Ready."
        })
      )

    build = closed["case"]["nextWorkId"]

    for fields <- [
          %{"state" => "in_progress"},
          %{"state" => "blocked", "reason" => "Bid <ceiling>"}
        ] do
      ok(
        work.(
          "marta",
          Map.merge(%{"action" => "update", "requestId" => unique("u"), "id" => build}, fields)
        )
      )
    end

    refute_received {:instance_mail, _}
    assert {:ok, %{sent: 1, failed: 0}} = send_mails(network)
    message = mail()
    assert message["to"] == [email(network, "marta")]
    assert message["subject"] =~ "3"
    text = message["text"]

    for wanted <- [
          "Case advanced",
          "Case blocked",
          "Proposals",
          "Acme <b>",
          "Implementación",
          "Bid <ceiling>",
          "marta",
          "/n/#{network}/cases/#{case_id}",
          "unsubscribe",
          id
        ] do
      assert text =~ wanted, wanted
    end

    refute text =~ "SECRET DESCRIPTION"
    refute message["html"] =~ "SECRET DESCRIPTION"
    refute message["html"] =~ "<ceiling>"
    assert message["html"] =~ "&lt;ceiling&gt;"
    refute message["subject"] =~ "\n"

    assert {:ok, %{sent: 0}} = send_mails(network)
  end

  test "I18N2 the mail is in the language of the person", %{tool: tool, network: network} do
    ok(subscribe(tool, "marta", ["case.started"]))
    user_id = user_id_of(network, "marta")

    :ok =
      Tejente.Accounts.Users.Application.ChangeLocale.run(%{
        actor: Actor.user(user_id, []),
        locale: "es"
      })

    start(tool)
    assert {:ok, %{sent: 1}} = send_mails(network)
    message = mail()
    assert message["text"] =~ "Caso iniciado"
    assert message["subject"] =~ "Caso iniciado"
  end

  test "WF47 with no mail configured it subscribes and says that nothing will be sent", %{
    tool: tool,
    network: network
  } do
    no_instance_mail()
    subscribed = ok(subscribe(tool, "marta", ["case.started"]))
    assert subscribed["mail"] == false
    assert subscribed["mailNote"] =~ "nothing will be sent"

    start(tool)
    assert {:ok, %{sent: 0, failed: 0}} = send_mails(network)

    # it is kept, and goes out once there is mail
    instance_mail()
    assert {:ok, %{sent: 1}} = send_mails(network)
  end

  test "WF48 neither the address nor the text of a mail reaches the log", %{
    tool: tool,
    network: network
  } do
    ok(subscribe(tool, "marta", ["case.started"]))
    start(tool, "Confidential name")
    address = email(network, "marta")

    level = Logger.level()
    Logger.configure(level: :info)
    on_exit(fn -> Logger.configure(level: level) end)

    refused =
      capture_log(fn ->
        instance_mail(422)
        assert {:ok, %{sent: 0, failed: 1}} = send_mails(network)
      end)

    raised =
      capture_log(fn ->
        config = Application.get_env(:tejente_web, Mail)

        Application.put_env(
          :tejente_web,
          Mail,
          Keyword.put(config, :post, fn _, _, body -> raise "cannot send #{body}" end)
        )

        assert {:ok, %{sent: 0, failed: 1}} = send_mails(network)
      end)

    sent =
      capture_log(fn ->
        instance_mail()
        assert {:ok, %{sent: 1}} = send_mails(network)
      end)

    assert raised =~ "RuntimeError"

    for log <- [refused, raised, sent] do
      refute log =~ address
      refute log =~ "Confidential name"
    end
  end

  test "WF5 WF44 what is sent is checked against the network as it is when sending", %{
    tool: tool,
    network: network,
    port: port
  } do
    lead = member(network, "lead", :person, ["role:partner"])

    draft =
      ok(
        tool.("marta", %{
          "action" => "create",
          "requestId" => unique("w"),
          "area" => "drafts",
          "name" => "Hidden draft",
          "phases" => [
            %{
              "name" => "p",
              "responsible" => %{"person" => "marta"},
              "closes" => "c",
              "workTitle" => "t"
            }
          ]
        })
      )

    ok(
      call(port, lead, network, "workflow", %{
        "action" => "subscribe",
        "requestId" => unique("s"),
        "id" => draft["workflowId"],
        "events" => [%{"event" => "workflow.archived"}]
      })
    )

    ok(
      tool.("marta", %{
        "action" => "archive",
        "requestId" => unique("a"),
        "id" => draft["workflowId"],
        "reason" => "Secret reason."
      })
    )

    # what a run holds from its start: here `lead` still approves in the area
    d = Composition.scheduled_deps(network)
    revoke_role(network, "lead", "role:partner")

    assert {:ok, %{sent: 0, failed: 0}} = SendMails.run(d)
    refute_received {:instance_mail, _}

    assert %{"subscriptions" => []} =
             ok(call(port, lead, network, "workflow", %{"action" => "subscriptions"}))
  end

  test "WF45 a value cannot forge a line of the plain text" do
    item = %{
      name: "case.cancelled",
      workflow: "Proposals",
      case: "Acme\nBy: mallory",
      reason: "Over.\r\nBy: mallory\u2028By: eve\u0085By: oscar",
      actor: "marta",
      at: ~U[2026-12-26 10:00:00Z],
      subscription_id: "wfsub_1"
    }

    %{text: text} =
      WorkflowMail.build(%{
        email: "marta@example.com",
        network: "acme",
        network_name: "Acme",
        names: %{},
        locale: "en",
        items: [item]
      })

    lines = String.split(text, ~r/[\r\n\x{0085}\x{2028}\x{2029}]/u)
    assert Enum.filter(lines, &String.starts_with?(&1, "By:")) == ["By: marta"]
    assert "Case: Acme By: mallory" in lines
  end

  test "XP2 the mail says which system has the work" do
    item = %{
      name: "case.advanced",
      workflow: "Delivery",
      case: "Acme",
      assignees: [],
      system: "Builder",
      actor: "marta",
      at: ~U[2026-12-26 10:00:00Z],
      subscription_id: "wfsub_1"
    }

    %{text: text} =
      WorkflowMail.build(%{
        email: "marta@example.com",
        network: "acme",
        network_name: "Acme",
        names: %{},
        locale: "en",
        items: [item]
      })

    assert text =~ "Who has it: Builder"
  end

  test "WF44 the scheduler sends them", %{tool: tool, network: network} do
    assert :workflow_mails in Scheduler.processes()
    ok(subscribe(tool, "marta", ["case.started"]))
    start(tool)

    # the projection of the networks context learns of the network from its outbox, not drained here
    d = Composition.scheduled_deps(network)
    :ok = d.network_status.record(d.scope, :active)

    assert %{status: :ran} =
             Scheduler.tick(:workflow_mails,
               handle: nil,
               deps: &Composition.scheduled_deps/1,
               network_status: Tejente.Knowledge.Shared.Infrastructure.EctoNetworkStatus
             )

    assert mail()["text"] =~ "Acme"
  end
end
