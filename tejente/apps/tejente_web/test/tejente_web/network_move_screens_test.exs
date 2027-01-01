defmodule TejenteWeb.NetworkMoveScreensTest do
  # SPRINT-182, the whole path over the web: the administrator exports, the instance account imports, the
  # administrator joins and invites who waits, and they work where they left. Real connections, the disk vault
  # and the mail of the instance, and it changes the environment of the node.
  use ExUnit.Case, async: false

  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  import Plug.Conn
  import TejenteWeb.Test.McpHelpers
  import TejenteWeb.Test.NetworkMailHelpers

  alias Tejente.Knowledge.Cases.Application.Start
  alias Tejente.Knowledge.Claims.Application.Decide
  alias Tejente.Knowledge.Exports.Application.{Prepare, Status}
  alias Tejente.Knowledge.ExternalSystems.Application.Deliver
  alias Tejente.Knowledge.ExternalSystems.Domain.{Endpoint, ExternalSystem}
  alias Tejente.Knowledge.Follows.Application.{SendMails, Subscribe}
  alias Tejente.Knowledge.Shared.Infrastructure.Repo
  alias Tejente.Knowledge.Work.Application.Close
  alias Tejente.Knowledge.Workflows.Application.Propose
  alias TejenteWeb.Composition

  alias TejenteWeb.Test.{
    AuthHelpers,
    BrowserUpload,
    ImportHelpers,
    OAuthFlow,
    RecordingSender
  }

  @endpoint TejenteWeb.Endpoint

  setup_all do
    real_connections()
    ImportHelpers.exports!("move-screens")
    use_disk_vault()
    %{port: start_server().port}
  end

  setup do
    restore_mail()
    instance_mail()
    network_answers()
    RecordingSender.use_in_test()
    :ok
  end

  defp req, do: unique("r")

  # a network with a workflow whose second phase is of an external system, a case waiting at it, another whose
  # first work is Pedro's, and Pedro following how cases move
  defp source do
    network =
      create_network(unique("home"), [
        %{"id" => "projects", "owner" => "role:partner", "policy" => %{"level" => "open"}}
      ])

    marta = AuthHelpers.create_user()
    add_member(network, marta, "marta", ["role:partner"], true)
    pedro = AuthHelpers.create_user()
    add_member(network, pedro, "pedro", ["role:partner"])
    d = Composition.scheduled_deps(network)

    system = %ExternalSystem{
      id: "extsys_a",
      name: "Builder",
      created_by: "marta",
      created_at: DateTime.utc_now(),
      confirmed: %Endpoint{
        url: "https://builder.example.com/hook",
        secret: "whsec_" <> Base.encode64(String.duplicate("k", 32)),
        areas: :all
      }
    }

    :ok = d.uow.in_areas(d.scope, [], &d.external_systems.insert(&1, system))
    phase = &%{name: &1, responsible: &2, closes: "c", work_title: "#{&1} {case}"}

    {:ok, created} =
      Propose.run(d, "marta", %{
        request_id: req(),
        area: "projects",
        name: "Delivery",
        phases: [
          Map.put(phase.("plan", %{person: "pedro"}), :next, "build"),
          phase.("build", %{system: "extsys_a"})
        ]
      })

    {:ok, _} =
      Decide.run(d, "marta", %{request_id: req(), ids: [created.version_id], action: :approve})

    {:ok, _} =
      Subscribe.run(d, "pedro", %{
        request_id: req(),
        area: "projects",
        events: [%{event: "case.advanced", title: "pedro saw it move"}]
      })

    {:ok, acme} = Start.run(d, "marta", %{request_id: req(), area: "projects", name: "Acme"})
    %{case: %{next_work_id: built}} = finish(d, acme.work_id)
    {:ok, _} = Start.run(d, "marta", %{request_id: req(), area: "projects", name: "Beta"})

    %{network: network, marta: marta, pedro: pedro, system_work: built}
  end

  defp finish(d, work_id) do
    cmd = %{request_id: req(), id: work_id, outcome: :done, reason: "Planned."}
    {:ok, result} = Close.run(d, "pedro", cmd)
    result
  end

  # a browser of `user`, reading in Spanish
  defp browser(user), do: init_test_session(build_conn(), %{"user_token" => user.token})

  # the export, as its page does it: asked for, prepared by the server and downloaded from the link
  defp exported(network, marta) do
    {:ok, view, _} = live(browser(marta), "/n/#{network}/settings/export")
    view |> element("#export-request") |> render_click()
    d = Composition.scheduled_deps(network)
    {:ok, [%{id: id}]} = Status.run(d, marta.actor)
    :ok = Prepare.run(d, id)
    send(view.pid, :poll)
    assert has_element?(view, "a#export-download")

    conn = get(browser(marta), "/n/#{network}/exports/#{id}/download")
    assert conn.status == 200
    conn.resp_body
  end

  # the import, as the instance account's page does it: sent by parts and handed over
  defp imported(bytes, copy, email) do
    instance = AuthHelpers.create_user(["instance_admin"])
    base = "/admin/networks/imports"

    sheet = BrowserUpload.open(browser(instance), "/admin/networks/import")
    asked = %{"request_id" => req(), "size" => byte_size(bytes), "email" => email}

    %{"id" => id, "part_size" => size, "parts" => parts} =
      sheet |> BrowserUpload.fetch(:post, base, asked) |> json_response(200)

    for number <- 1..parts do
      from = (number - 1) * size
      part = binary_part(bytes, from, min(size, byte_size(bytes) - from))
      conn = BrowserUpload.fetch(sheet, :put, "#{base}/#{id}/parts/#{number}", part)
      assert conn.status == 204
    end

    params = %{"email" => email, "network_id" => copy}
    conn = BrowserUpload.fetch(sheet, :post, "#{base}/#{id}/submit", params)
    assert %{"state" => "queued"} = json_response(conn, 200)
    ImportHelpers.run()

    {:ok, page, _} = live(browser(instance), "/admin/networks/import")
    assert has_element?(page, "#import-#{id}", "Importada")
    refute render(page) =~ "Beta"
  end

  # the path of the invitation mailed to `email`
  defp invitation_to(email) do
    receive do
      {:instance_mail, %{"to" => to, "text" => text}} ->
        case to == email or to == [email] do
          true ->
            case Regex.run(~r{/invitations/[^\s"<]+}, text) do
              [path] -> path
              nil -> invitation_to(email)
            end

          false ->
            invitation_to(email)
        end
    after
      2_000 -> flunk("no invitation mailed to #{email}")
    end
  end

  # over the web: the page of the link, then «Unirme»
  defp accept(path, user) do
    assert browser(user) |> get(path) |> html_response(200)
    conn = post(browser(user), path <> "/accept")
    assert "/n/" <> _ = redirected_to(conn)
  end

  defp flush_mail do
    receive do
      {:instance_mail, _} -> flush_mail()
    after
      0 -> :ok
    end
  end

  defp count(table, network) do
    [[n]] = Repo.query!("SELECT count(*) FROM #{table} WHERE network_id = $1", [network]).rows
    n
  end

  # whether an agent with a key of `network` that is `pedro`'s can use `asked`
  defp key_opens?(pedro, network, asked, port) do
    conn =
      AuthHelpers.with_api_key_of(
        Plug.Test.conn(:get, "/"),
        pedro,
        member_permissions(),
        network
      )

    call(port, token(conn), asked, "whoami", %{})[:error?] == false
  end

  # whether a PIN is mailed to an agent that asks for `copy` with `pedro`'s e-mail
  defp oauth_pin(pedro, copy) do
    OAuthFlow.pilot([copy])
    client = OAuthFlow.register()
    verifier = OAuthFlow.verifier()
    conn = OAuthFlow.open(OAuthFlow.authorize_params(client, copy, verifier))
    OAuthFlow.submit(conn, "/oauth/authorize/email", %{"email" => pedro.email})
    pin = OAuthFlow.received_pin()
    instance_mail()
    pin
  end

  # who waits: nothing by the web, by an API key or by an agent connecting with their e-mail
  defp refute_access(%{network: home, pedro: pedro}, copy, port) do
    assert {:error, {_, %{to: "/networks"}}} = live(browser(pedro), "/n/#{copy}/work")
    assert key_opens?(pedro, home, home, port)
    refute key_opens?(pedro, home, copy, port), "a key of the network they come from opened it"
    refute key_opens?(pedro, copy, copy, port)
    assert oauth_pin(pedro, copy) == nil
  end

  test "NI19 NI22 the whole path: export, import, invite who waits and work where they left",
       %{port: port} do
    source = source()
    %{network: network, marta: marta, pedro: pedro, system_work: work_id} = source
    copy = "moved-#{System.unique_integer([:positive])}"

    bytes = exported(network, marta)
    flush_mail()
    imported(bytes, copy, marta.email)

    # nothing is sent to the system before it is confirmed here
    d = Composition.scheduled_deps(copy)
    {:ok, _} = Deliver.run(d)
    refute_receive {:external_message, _}, 100

    admin_link = invitation_to(marta.email)
    refute_access(source, copy, port)
    accept(admin_link, marta)

    # «Invitar a todos», twice and from two windows: one invitation
    members = "/n/#{copy}/admin?tab=members"
    {:ok, view, _} = live(browser(marta), members)
    {:ok, other, _} = live(browser(marta), members)
    assert has_element?(view, "[data-awaiting=pedro]", pedro.email)
    flush_mail()
    view |> element("#invite-awaiting-all") |> render_click()
    render_click(with_target(other, "#awaiting"), "invite_all", %{})
    render_click(with_target(view, "#awaiting"), "invite_all", %{})
    link = invitation_to(pedro.email)

    assert count("networks.invitations", copy) == 2
    assert [[1]] = invitations_of("pedro", copy)
    refute_access(source, copy, port)

    # nothing of what happened before joining is mailed
    d = Composition.scheduled_deps(copy)
    assert {:ok, %{sent: 0}} = SendMails.run(d)

    accept(link, pedro)
    # the same three doors, once joined
    assert key_opens?(pedro, copy, copy, port)
    assert oauth_pin(pedro, copy) =~ ~r/^\d{6}$/
    {:ok, works, _} = live(browser(pedro), "/n/#{copy}/work")
    assert render(works) =~ "plan Beta"

    # the settings say how many wait, under the text of the tile
    {:ok, settings, _} = live(browser(marta), "/n/#{copy}/settings")
    assert has_element?(settings, "#tile-systems.cj-tile-warn .cj-menu-body", "1 por confirmar")

    # the imported system is confirmed from its page, and its workflow notifies it
    {:ok, page, _} = live(browser(marta), "/n/#{copy}/settings/systems/extsys_a")
    flush_mail()
    page |> element("#make-secret") |> render_click()
    assert has_element?(page, "#secret-value", "whsec_")
    assert_receive {:instance_mail, %{"text" => text}}, 2_000
    [_, pin] = Regex.run(~r/^(\d{6})$/m, text)
    page |> form("#pin-form", pin: pin) |> render_submit()
    render_async(page, 5000)
    assert_receive {:external_message, test}
    assert %{"type" => "test"} = JSON.decode!(test.body)
    refute has_element?(page, "#waiting-confirmation")

    {:ok, _} = Deliver.run(Composition.scheduled_deps(copy))
    assert_receive {:external_message, notice}, 1_000
    assert %{"actions" => %{"work_id" => ^work_id}} = JSON.decode!(notice.body)

    # an event of after joining reaches their mail
    d = Composition.scheduled_deps(copy)
    {:ok, zeta} = Start.run(d, "marta", %{request_id: req(), area: "projects", name: "Zeta"})
    finish(d, zeta.work_id)
    flush_mail()
    {:ok, _} = SendMails.run(Composition.scheduled_deps(copy))
    assert_receive {:instance_mail, %{"subject" => subject, "to" => to}}, 2_000
    assert to in [pedro.email, [pedro.email]]
    assert subject =~ "pedro saw it move"
  end

  defp invitations_of(actor_id, network),
    do:
      Repo.query!(
        "SELECT count(*) FROM networks.invitations WHERE network_id = $1 AND actor_id = $2",
        [network, actor_id]
      ).rows
end
