defmodule TejenteWeb.Mcp.WorkflowMailTemplatesTest do
  # SPRINT-126 (WF49–WF54, ADR-125): own titles and templates, the summary of a finished case and leaving from
  # the mail, over MCP, the real mail adapter (its posts reach the test) and the public page, in a network of
  # simulation this test creates. No mail leaves the machine.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog
  import Phoenix.ConnTest
  import Plug.Conn
  import TejenteWeb.Test.McpHelpers
  import TejenteWeb.Test.NetworkMailHelpers

  alias Tejente.Knowledge.Follows.Application.SendMails
  alias Tejente.Networks.Networks.Application.{DeleteNetwork, SuspendNetwork}
  alias Tejente.Shared.Actor
  alias TejenteWeb.{Composition, UnsubscribeToken}
  alias TejenteWeb.Mail.WorkflowMail

  @endpoint TejenteWeb.Endpoint

  @areas [%{"id" => "offers", "owner" => "role:partner", "policy" => %{"level" => "open"}}]

  setup_all do
    real_connections()
    start_server()
  end

  setup %{port: port} do
    restore_mail()
    instance_mail()
    network = create_network(unique("mails"), @areas)
    marta = member(network, "marta", :person, ["role:partner"])

    tool = fn name, args -> call(port, marta, network, name, args) end
    workflow!(tool)
    {:ok, tool: tool, network: network}
  end

  defp workflow!(tool) do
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
        "workTitle" => "Build {case}"
      }
    ]

    created =
      ok(
        tool.("workflow", %{
          "action" => "create",
          "requestId" => unique("w"),
          "area" => "offers",
          "name" => "Proposals",
          "phases" => phases
        })
      )

    ok(
      tool.("decide", %{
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

  defp subscribe(tool, events),
    do:
      tool.("workflow", %{
        "action" => "subscribe",
        "requestId" => unique("s"),
        "area" => "offers",
        "events" => events
      })

  defp start(tool, name \\ "Acme"),
    do:
      ok(
        tool.("workflow", %{
          "action" => "case-start",
          "requestId" => unique("c"),
          "area" => "offers",
          "name" => name
        })
      )

  defp close(tool, id),
    do:
      ok(
        tool.("work", %{
          "action" => "close",
          "requestId" => unique("x"),
          "id" => id,
          "outcome" => "done",
          "reason" => "Ready."
        })
      )["case"]["nextWorkId"]

  defp block(tool, id, reason) do
    for fields <- [%{"state" => "in_progress"}, %{"state" => "blocked", "reason" => reason}] do
      ok(
        tool.(
          "work",
          Map.merge(%{"action" => "update", "requestId" => unique("u"), "id" => id}, fields)
        )
      )
    end
  end

  defp send_mails(network), do: SendMails.run(Composition.scheduled_deps(network))

  defp mails(acc \\ []) do
    receive do
      {:instance_mail, body} -> mails(acc ++ [body])
    after
      0 -> acc
    end
  end

  # the token of the link of a mail
  defp stop_token(message) do
    assert [_, token] = Regex.run(~r{/unsubscribe#([A-Za-z0-9._-]+)}, message["text"])
    token
  end

  defp stop_post(path, body), do: post(build_conn(), "/unsubscribe/" <> path, body)

  defp answer(path, token) do
    conn = stop_post(path, %{"token" => token})
    {conn.status, json_response(conn, conn.status)}
  end

  defp mailed(tool, network) do
    ok(subscribe(tool, [%{"event" => "case.started"}]))
    start(tool)
    assert {:ok, %{sent: 1}} = send_mails(network)
    assert [message] = mails()
    message
  end

  defp subscriptions(tool),
    do: ok(tool.("workflow", %{"action" => "subscriptions"}))["subscriptions"]

  test "WF49 an unknown field and one of another event are refused over MCP", %{tool: tool} do
    for {entry, field} <- [
          {%{"event" => "case.blocked", "title" => "{{case.nmae}}"}, "{{case.nmae}}"},
          {%{"event" => "case.blocked", "body" => "{{summary}}"}, "{{summary}}"}
        ] do
      assert %{error?: true, body: %{"error" => %{"message" => message}}} =
               subscribe(tool, [entry])

      assert message =~ field
      assert message =~ "case.id, phase, link, reason, assignee"
    end

    assert subscriptions(tool) == []
  end

  test "WF50 a block with its own title goes alone, filled in, apart from the grouped one", %{
    tool: tool,
    network: network
  } do
    title = "URGENTE: {{case.name}} bloqueado en {{phase}}"

    body = "Motivo: {{reason}}\nQuién: {{assignee}} ({{actor}}) en {{area}}\n{{link}}"

    assert %{"events" => [_, %{"title" => ^title, "body" => ^body}]} =
             ok(
               subscribe(tool, [
                 %{"event" => "case.started"},
                 %{"event" => "case.blocked", "title" => title, "body" => body}
               ])
             )

    %{"caseId" => case_id, "workId" => analyse} = start(tool)
    block(tool, close(tool, analyse), "Bid ceiling.")

    assert {:ok, %{sent: 2}} = send_mails(network)
    assert [grouped, own] = mails()
    assert grouped["subject"] =~ "Case started"
    refute grouped["text"] =~ "Bid ceiling."

    assert own["subject"] == "URGENTE: Acme bloqueado en Implementación"

    assert own["text"] =~
             "Motivo: Bid ceiling.\nQuién: marta (marta) en offers\nhttp"

    assert own["text"] =~ "/n/#{network}/cases/#{case_id}"
    assert own["html"] =~ ~r{<a href="[^"]+/n/#{network}/cases/#{case_id}">}

    assert grouped["text"] =~ ~r/Date: .+ UTC\n/

    for message <- [grouped, own] do
      # HTML shows words for the link; the address is in the plain text
      assert message["html"] =~ ~r{<a href="[^"]+/unsubscribe#[^"]+">Stop these mails</a>}
      refute message["html"] =~ ~r{>[^<]*/unsubscribe#}
      assert stop_token(message) != ""
      assert message["text"] =~ "workflow unsubscribe"
      refute message["text"] =~ "SECRET DESCRIPTION"
    end
  end

  test "WF54 a name with braces, HTML or a line break is text: no fields, tags or headers" do
    item = %{
      name: "case.cancelled",
      workflow: "Proposals",
      case: "{{reason}} <b>x</b>\r\nBcc: eve@example.test\u202E",
      case_id: "case_1",
      reason: "HIDDEN {{link}}",
      actor: "marta",
      at: ~U[2026-12-26 10:00:00Z],
      subscription_id: "wfsub_1",
      template: %{
        title: "{{case.name}}\n{{date}}\u2066",
        body: "<a href=\"https://evil.test\">{{case.name}}</a>\n{{link}}\n👩‍👩‍👧 Ñandú עברית"
      }
    }

    input = %{
      email: "marta@example.com",
      network: "acme",
      network_name: "Acme",
      names: %{},
      locale: "en",
      items: [item],
      over_limit: false
    }

    %{subject: subject, text: text, html: html} = WorkflowMail.build(input)

    refute subject =~ ~r/[\r\n\x{2028}\x{2029}\x{202A}-\x{202E}\x{2066}-\x{2069}]/u
    assert subject =~ "{{reason}} <b>x</b> Bcc: eve@example.test"
    refute subject =~ "HIDDEN"

    assert text =~ "{{reason}} <b>x</b> Bcc: eve@example.test"
    refute text =~ "HIDDEN"
    refute text =~ ~r/^Bcc:/m
    refute text =~ ~r/[\x{202E}]/u
    assert text =~ "👩‍👩‍👧 Ñandú עברית"

    refute html =~ "<b>"
    refute html =~ ~s(<a href="https://evil.test)
    assert html =~ "&lt;a href="
    assert html =~ "👩‍👩‍👧 Ñandú עברית"

    # the case and the way to stop: the only links, both to this server
    assert [_, _] = links = Regex.scan(~r/<a href="([^"]*)"/, html)
    base = TejenteWeb.SignedLinks.base()
    assert Enum.all?(links, fn [_, href] -> String.starts_with?(href, base <> "/") end)

    # the default mail strips the overrides from its subject too
    default = WorkflowMail.build(%{input | items: [Map.delete(item, :template)]})
    refute default.subject =~ ~r/[\r\n\x{202E}]/u
    refute default.html =~ "<b>"
  end

  test "WF52 the mail of a finished case carries its summary", %{tool: tool, network: network} do
    ok(subscribe(tool, [%{"event" => "case.finished"}]))
    %{"workId" => analyse} = start(tool)
    build = close(tool, analyse)
    close(tool, build)

    assert {:ok, %{sent: 1}} = send_mails(network)
    assert [message] = mails()
    text = message["text"]

    assert text =~ "Summary"
    assert text =~ ~r/Análisis: done, closed by marta, \d+ s/
    assert text =~ ~r/Implementación: done, closed by marta, \d+ s/
    assert text =~ ~r/Total: \d+ s/
    refute text =~ "SECRET DESCRIPTION"
    assert message["html"] =~ "Análisis: done"
  end

  test "WF52 a template of case.finished places the summary", %{tool: tool, network: network} do
    ok(subscribe(tool, [%{"event" => "case.finished", "body" => "Done:\n{{summary}}\nBye."}]))
    %{"workId" => analyse} = start(tool)
    close(tool, close(tool, analyse))

    assert {:ok, %{sent: 1}} = send_mails(network)
    assert [%{"text" => text}] = mails()
    assert text =~ ~r/Done:\nAnálisis: done, closed by marta, \d+ s\nImplementación/
    assert text =~ "Bye."
  end

  test "WF51 the grouped mail above the limit says so", %{tool: _tool} do
    item = %{
      name: "case.started",
      case: "Acme",
      at: ~U[2026-12-26 10:00:00Z],
      subscription_id: "wfsub_1"
    }

    mail =
      WorkflowMail.build(%{
        email: "marta@example.com",
        network: "acme",
        network_name: "Acme",
        names: %{},
        locale: "es",
        items: [item],
        over_limit: true
      })

    assert mail.text =~ "en la última hora"
    assert mail.html =~ "en la última hora"
    # only what fits in one mail comes, and what waits too long is not sent
    assert mail.text =~ "lo que ha cabido"
    assert mail.text =~ "48 horas"
    refute mail.text =~ "No se pierde nada"

    assert mail.html =~ ">Dejar de recibir estos correos</a>"
  end

  test "WF45 the Spanish mail says Flujo, and dates say UTC, also in the date field" do
    item = %{
      name: "case.started",
      workflow: "Propuestas",
      case: "Acme",
      at: ~U[2026-12-26 10:00:00Z],
      subscription_id: "wfsub_1"
    }

    input = %{
      email: "marta@example.com",
      network: "acme",
      network_name: "Acme",
      names: %{},
      locale: "es",
      items: [item]
    }

    text = WorkflowMail.build(input).text
    assert text =~ "Flujo: Propuestas\n"
    refute text =~ "Workflow:"
    assert text =~ "Fecha: 26 dic 2026, 10:00 UTC\n"

    own = WorkflowMail.build(%{input | items: [Map.put(item, :template, %{body: "{{date}}."})]})
    assert own.text =~ "26 dic 2026, 10:00 UTC.\n"
  end

  test "WF53 the GET ends nothing and the POST ends that subscription", %{
    tool: tool,
    network: network
  } do
    message = mailed(tool, network)
    token = stop_token(message)

    page = get(build_conn(), "/unsubscribe")
    assert html_response(page, 200) =~ "/assets/js/unsubscribe.js"
    refute page.resp_body =~ "Proposals"
    assert [%{}] = subscriptions(tool)

    assert {200, %{"workflow" => "Proposals"}} = answer("open", token)
    assert [%{}] = subscriptions(tool)
    assert get(build_conn(), "/unsubscribe/confirm?token=" <> token).status == 404
    assert [%{}] = subscriptions(tool)

    assert {200, %{"message" => _}} = answer("confirm", token)
    assert subscriptions(tool) == []

    start(tool, "Next")
    assert {:ok, %{sent: 0}} = send_mails(network)
    assert mails() == []
  end

  test "WF53 used, forged, unknown, other-kind, suspended and deleted answer the same", %{
    tool: tool,
    network: network
  } do
    token = stop_token(mailed(tool, network))
    unknown = UnsubscribeToken.sign(network, "wfsub_nope")
    elsewhere = UnsubscribeToken.sign("no-such-network", "wfsub_1")

    # a token of this server with the same claims and the salt of another kind
    [%{"subscriptionId" => id}] = subscriptions(tool)

    other_kind =
      Phoenix.Token.sign(@endpoint, "custody download", %{network: network, subscription: id})

    {gone, dead} = answer("confirm", unknown)
    assert gone == 404

    for bad <- [token <> "x", "forged", "", elsewhere, other_kind, nil, %{"a" => 1}],
        path <- ~w(open confirm) do
      assert answer(path, bad) == {404, dead}, inspect({path, bad})
    end

    assert [%{}] = subscriptions(tool)

    {:ok, _} = SuspendNetwork.run(%{actor: Actor.system(), id: network})
    assert answer("open", token) == {404, dead}
    assert answer("confirm", token) == {404, dead}

    {:ok, _} = DeleteNetwork.run(%{actor: Actor.system(), id: network})
    assert answer("open", token) == {404, dead}
    assert answer("confirm", token) == {404, dead}
  end

  test "WF53 a used link answers as a forged one", %{tool: tool, network: network} do
    token = stop_token(mailed(tool, network))
    assert {200, _} = answer("confirm", token)
    assert answer("confirm", token) == answer("confirm", "forged")
    assert answer("open", token) == answer("open", "forged")
  end

  test "WF53 the page is closed to caches, referrers, other scripts and forged posts, and the token is in no log",
       %{tool: tool, network: network} do
    token = stop_token(mailed(tool, network))
    level = Logger.level()
    Logger.configure(level: :debug)
    on_exit(fn -> Logger.configure(level: level) end)

    log =
      capture_log(fn ->
        for conn <- [
              get(build_conn(), "/unsubscribe"),
              stop_post("open", %{"token" => token}),
              stop_post("open", %{"token" => "forged"})
            ] do
          assert get_resp_header(conn, "cache-control") == ["no-store"]
          assert get_resp_header(conn, "referrer-policy") == ["no-referrer"]
          assert get_resp_header(conn, "x-robots-tag") == ["noindex, nofollow"]
          assert [csp] = get_resp_header(conn, "content-security-policy")
          assert csp =~ "default-src 'none'"
        end

        assert_error_sent 403, fn ->
          build_conn()
          |> Map.update!(:private, &Map.delete(&1, :plug_skip_csrf_protection))
          |> post("/unsubscribe/confirm", %{"token" => token})
        end

        assert [%{}] = subscriptions(tool)
        assert {200, _} = answer("confirm", token)
      end)

    assert log =~ "/unsubscribe/confirm"
    refute log =~ token
  end
end
