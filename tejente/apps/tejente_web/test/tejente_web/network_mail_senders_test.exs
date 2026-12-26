defmodule TejenteWeb.NetworkMailSendersTest do
  # ML7: every sender of a network uses its mail, then the one of the instance, then none.
  use TejenteWeb.Test.ConnCase, async: false

  import TejenteWeb.Test.NetworkMailHelpers

  alias Tejente.Knowledge.Documents.Application.Deposit
  alias Tejente.Knowledge.Secrets.Application.{Create, RequestSecret}
  alias Tejente.Knowledge.Subscriptions.Application.DeliverNotices
  alias Tejente.Networks.Settings.Application.SharingSettings
  alias Tejente.NetworksContracts.RoleExpired
  alias Tejente.Shared.Actor
  alias TejenteWeb.{Composition, InvitationLink, RoleExpiredNotifier}
  alias TejenteWeb.Test.McpHelpers

  @network "estudio"
  # by its own, by the one of the instance, by none
  @ways [:own, :instance, :none]

  setup %{conn: conn} do
    McpHelpers.use_disk_vault()
    restore_mail()
    network_answers()

    McpHelpers.create_network(@network, [
      %{"id" => "projects", "owner" => "role:partner", "policy" => %{"level" => "open"}}
    ])

    {ana_conn, ana} = log_in(conn)
    McpHelpers.add_member(@network, ana, "ana", ["role:partner"], true)
    {_, luis} = log_in(build_conn())
    McpHelpers.add_member(@network, luis, "luis", ["role:partner"])

    %{conn: ana_conn, ana: ana}
  end

  defp way(:own, ana) do
    instance_mail()
    own_mail(@network, ana)
  end

  defp way(:instance, ana) do
    instance_mail()

    :ok =
      Tejente.Networks.Settings.Application.RemoveNetworkMail.run(%{
        actor: Actor.user(ana.id, []),
        network: @network
      })
  end

  defp way(:none, _ana), do: no_instance_mail()

  # which way the next message went, or nil
  defp went(timeout \\ 0) do
    receive do
      {:network_mail, _} -> :own
      {:instance_mail, _} -> :instance
    after
      timeout -> :none
    end
  end

  defp each_way(ana, fun) do
    # :none last, after the network's own has been removed
    for way <- @ways do
      way(way, ana)
      fun.(way)
    end
  end

  test "ML7 the invitation (screens)", %{ana: ana} do
    invitation = %{
      network_id: @network,
      email: "nueva@estudio.es",
      actor_id: "nueva",
      expires_at: DateTime.utc_now()
    }

    each_way(ana, fn way ->
      sent = InvitationLink.deliver(invitation, "token", "Estudio")
      assert sent.mail == if(way == :none, do: :unavailable, else: :sent)
      assert sent.link =~ "/invitations/token"
      assert went() == way
    end)
  end

  test "ML7 the invitation the instance account makes keeps its link hidden with any mail", %{
    ana: ana
  } do
    way(:own, ana)
    no_instance_mail()
    own_mail(@network, ana)

    invitation = %{
      network_id: @network,
      email: "nueva@estudio.es",
      actor_id: "nueva",
      expires_at: DateTime.utc_now()
    }

    assert %{mail: :sent, link: nil} =
             InvitationLink.deliver_as_instance(invitation, "token", "Estudio")
  end

  test "ML7 the invitation (MCP member tool)", %{ana: ana} do
    %{port: port} = McpHelpers.start_server()

    token =
      Plug.Test.conn(:get, "/")
      |> TejenteWeb.Test.AuthHelpers.with_api_key_of(
        ana,
        ~w(networks.member.manage networks.member.read),
        @network
      )
      |> McpHelpers.token()

    each_way(ana, fn way ->
      result =
        McpHelpers.call(port, token, @network, "member", %{
          "action" => "invite",
          "email" => "#{way}@estudio.es",
          "actorId" => "persona-#{way}",
          "kind" => "person",
          "roles" => []
        })

      assert %{error?: false, body: %{"mail" => mail}} = result
      assert mail == if(way == :none, do: "unavailable", else: "sent")
      assert went() == way
    end)
  end

  test "ML7 the notice of a shared document", %{ana: ana} do
    {:ok, _} =
      SharingSettings.run(%{
        actor: Actor.user(ana.id, []),
        network: @network,
        email_document_notices: true
      })

    each_way(ana, fn way ->
      deps = Composition.scheduled_deps(@network)

      {:ok, _} =
        Deposit.run(
          deps,
          "ana",
          %{
            request_id: "r-#{way}",
            area: "projects",
            title: "Plan #{way}",
            text: "# Plan #{way}",
            share_with: ["luis"]
          },
          %{key: "muse"}
        )

      {:ok, _} = DeliverNotices.run(deps)
      assert went() == way
    end)
  end

  test "ML7 the notice of an expired role", %{ana: ana} do
    each_way(ana, fn way ->
      assert :ok =
               RoleExpiredNotifier.handle(%RoleExpired{
                 network_id: @network,
                 actor_id: "luis",
                 role_id: "role:partner"
               })

      assert went() == way
    end)
  end

  defp pin(path, token),
    do: post(build_conn(), path, %{"token" => token, "network" => @network})

  defp secret_deps,
    do: elem(Composition.load_config(@network), 1) |> then(&Composition.deps(@network, &1))

  test "ML7 the PIN of a secret", %{ana: ana} do
    each_way(ana, fn way ->
      {:ok, sent} =
        Create.run(secret_deps(), "ana", %{
          subject: "Wifi",
          ciphertext: :crypto.strong_rand_bytes(32),
          iv: :crypto.strong_rand_bytes(12),
          recipient_email: "fuera@cliente.es",
          mail?: true,
          ttl_seconds: 3600,
          owner_user_id: ana.id
        })

      status = pin("/s/pin", sent.token).status
      assert status == if(way == :none, do: 503, else: 200)
      assert went(if(way == :none, do: 0, else: 2000)) == way
    end)
  end

  test "ML7 the PIN of a requested secret and the notice that it was pasted", %{ana: ana} do
    each_way(ana, fn way ->
      {:ok, asked} =
        RequestSecret.run(secret_deps(), "ana", %{
          subject: "Router",
          recipient_email: "fuera@cliente.es",
          mail?: true,
          owner_user_id: ana.id
        })

      status = pin("/s/paste/pin", asked.token).status
      assert status == if(way == :none, do: 503, else: 200)

      if way == :none do
        assert went() == :none
      else
        {body, ^way} = pin_mail()
        [_, code] = Regex.run(~r/\b(\d{6})\b/, body["text"])

        assert json_response(
                 post(build_conn(), "/s/paste/submit", %{
                   "token" => asked.token,
                   "network" => @network,
                   "pin" => code,
                   "secret_value" => "pasted"
                 }),
                 200
               )

        assert went(2000) == way
      end
    end)
  end

  defp pin_mail do
    receive do
      {:network_mail, body} -> {body, :own}
      {:instance_mail, body} -> {body, :instance}
    after
      2000 -> flunk("no PIN")
    end
  end
end
