defmodule TejenteWeb.WelcomeLiveTest do
  # ON19–ON27: step 2 of the onboarding of a network, where its administrator invites the first people.
  use TejenteWeb.Test.ConnCase, async: false

  alias Tejente.Networks.Memberships.Application.{ListInvitations, ListMembers}
  alias Tejente.Networks.Networks.Application.SuspendNetwork
  alias Tejente.Shared.Actor
  alias TejenteWeb.Test.McpHelpers

  @welcome "/n/estudio/welcome"
  @invite "/n/estudio/welcome/invite"

  # sends every message but those to an address with "fail"
  defmodule PickyMail do
    @behaviour TejenteWeb.Mail

    @impl true
    def deliver(message, config) do
      if delay = config[:delay], do: Process.sleep(delay)

      cond do
        message.to =~ "crash" ->
          raise "the mail service is gone"

        message.to =~ "fail" ->
          {:error, :mail_failed}

        true ->
          send(config[:notify], {:mail, message})
          :ok
      end
    end
  end

  setup %{conn: conn} do
    McpHelpers.create_network("estudio", McpHelpers.areas(), onboarding: :pending)
    {conn, ana} = log_in(conn)
    McpHelpers.add_member("estudio", ana, "ana", ["role:admin"], true)
    %{conn: conn, ana: ana}
  end

  defp with_mail(extra \\ []) do
    previous = Application.get_env(:tejente_web, TejenteWeb.Mail)

    Application.put_env(
      :tejente_web,
      TejenteWeb.Mail,
      [adapter: PickyMail, notify: self(), public_url: "http://localhost"] ++ extra
    )

    on_exit(fn ->
      if previous,
        do: Application.put_env(:tejente_web, TejenteWeb.Mail, previous),
        else: Application.delete_env(:tejente_web, TejenteWeb.Mail)
    end)
  end

  defp member(actor_id, admin \\ false) do
    {conn, user} = log_in(build_conn())
    McpHelpers.add_member("estudio", user, actor_id, [], admin)
    {conn, user}
  end

  defp invitations(ana) do
    {:ok, list} =
      ListInvitations.run(%{actor: Actor.user(ana.id, []), network: "estudio"})

    Map.new(list, &{&1.email, &1})
  end

  defp submit(view, text) do
    view |> element("#welcome-invite") |> render_submit(%{"emails" => text})
    sent(view)
  end

  # the batch leaves in a task of its own: waits for it to end, then the page has every answer
  defp sent(view) do
    for pid <- Task.Supervisor.children(TejenteWeb.MailTasks) do
      ref = Process.monitor(pid)
      assert_receive {:DOWN, ^ref, :process, ^pid, _}, 5_000
    end

    render(view)
  end

  defp text_of(html, selector),
    do: html |> LazyHTML.from_document() |> LazyHTML.query(selector) |> LazyHTML.text()

  defp links(html),
    do: ~r{/invitations/inv_[A-Za-z0-9_-]+} |> Regex.scan(html) |> List.flatten()

  describe "the gate" do
    test "ON19 sends the administrator of a new network from its address to the welcome",
         %{conn: conn} do
      assert {:error, {:live_redirect, %{to: @welcome}}} = live(conn, "/n/estudio")
      assert redirected_to(get(conn, "/n/estudio")) == @welcome
      assert redirected_to(get(conn, "/n/estudio/inbox")) == "/n/estudio/decide"
    end

    test "ON19 leaves every other address of the network alone", %{conn: conn} do
      for path <- ~w(connect explore activity admin today) do
        assert {:ok, _, _} = live(conn, "/n/estudio/#{path}")
      end

      assert {:ok, _, _} = live(conn, "/n/estudio/decide?tipo=propuestas")
      assert {:ok, _, _} = live(conn, "/n/estudio?tipo=propuestas")
    end

    test "ON20 a member who is not an administrator is not sent, and cannot open it" do
      {luis, _} = member("luis")

      assert {:ok, _, _} = live(luis, "/n/estudio")
      assert {:error, {:live_redirect, %{to: "/n/estudio"}}} = live(luis, @welcome)
      assert {:error, {:live_redirect, %{to: "/n/estudio"}}} = live(luis, @invite)
      assert redirected_to(get(luis, @welcome)) == "/n/estudio"
    end

    test "ON20 the instance account and an administrator of another network cannot open it" do
      {instance, _} = log_in(build_conn(), ["instance_admin"])
      {other, user} = log_in(build_conn())
      McpHelpers.create_network("otra")
      McpHelpers.add_member("otra", user, "omar", [], true)

      for conn <- [instance, other] do
        assert {:error, {:redirect, %{to: "/networks"}}} = live(conn, @welcome)
        assert {:error, {:redirect, %{to: "/networks"}}} = live(conn, "/n/estudio")
      end

      assert {:ok, _, _} = live(other, "/n/otra")
    end

    test "ON19 a suspended network does not show it", %{conn: conn} do
      {:ok, _} = SuspendNetwork.run(%{actor: Actor.system(), id: "estudio"})

      assert {:ok, _, _} = live(conn, "/n/estudio")
      assert {:error, {:live_redirect, %{to: "/n/estudio"}}} = live(conn, @welcome)
    end

    test "ON19 an administrator who loses the role on the page ends nothing", %{conn: conn} do
      {_, user} = member("eva", true)
      {:ok, view, _} = live(conn, @invite)

      {:ok, _} =
        Tejente.Networks.Memberships.Application.SetNetworkAdmin.run(%{
          actor: Actor.user(user.id, []),
          network: "estudio",
          actor_id: "ana",
          admin: false
        })

      assert {:error, {:live_redirect, %{to: "/n/estudio"}}} =
               view |> element("#welcome-later") |> render_click()
    end
  end

  describe "the page" do
    test "ON22 shows the network, the administrator, the two steps and the language selector",
         %{conn: conn} do
      {:ok, view, html} = live(conn, @invite)

      assert text_of(html, "#welcome-network") =~ "estudio"
      assert text_of(html, "#welcome-account") =~ "Administra la red"
      assert has_element?(view, ~s(#welcome-steps li[aria-current="step"]), "Invitar a tu equipo")
      assert has_element?(view, ~s(#welcome-steps li[data-state="pending"]), "Conectar tu agente")
      assert has_element?(view, ~s(#language-picker input[name="return_to"][value="#{@invite}"]))
      assert html =~ "Le sacarán más partido cuando la red pueda responder algo"
      assert html =~ "desde la pantalla de miembros"
      assert has_element?(view, "label[for=welcome-emails]", "Correos, uno por línea")
      assert has_element?(view, "textarea#welcome-emails[maxlength]")
    end

    test "ON27 \"later\" ends the onboarding, enters the network and it does not come back",
         %{conn: conn} do
      {:ok, view, _} = live(conn, @invite)

      assert {:error, {:live_redirect, %{to: "/n/estudio"}}} =
               view |> element("#welcome-later") |> render_click()

      assert {:ok, _, _} = live(conn, "/n/estudio")
      assert {:error, {:live_redirect, %{to: "/n/estudio"}}} = live(conn, @invite)

      {eva, _} = member("eva", true)
      assert {:ok, _, _} = live(eva, "/n/estudio")
    end

    test "ON27 the address alone does not end it", %{conn: conn} do
      {:ok, _, _} = live(conn, "/n/estudio/connect")
      assert {:error, {:live_redirect, %{to: @welcome}}} = live(conn, "/n/estudio")
    end
  end

  describe "the invitations" do
    test "ON23 invites the good lines as Member and keeps the others with their reason",
         %{conn: conn, ana: ana} do
      {_, luis} = member("luis")
      {:ok, view, _} = live(conn, @invite)

      html =
        submit(view, """
        marta@example.com
        sara@example.com\r
          pedro@example.com
        MARTA@example.com

        no-es-un-correo
        #{String.upcase(luis.email)}
        """)

      assert Map.keys(invitations(ana)) |> Enum.sort() ==
               ~w(marta@example.com pedro@example.com sara@example.com)

      assert %{actor_id: "marta", kind: :person, roles: ["role:member"], admin: false} =
               invitations(ana)["marta@example.com"]

      assert text_of(html, "#welcome-emails") ==
               "no-es-un-correo\n#{String.upcase(luis.email)}"

      assert has_element?(view, "#welcome-refused li", "no-es-un-correo")
      assert has_element?(view, "#welcome-refused li", "No es un correo válido")
      assert has_element?(view, "#welcome-refused li", "Ya es miembro de la red")
      assert has_element?(view, ~s(textarea[aria-invalid="true"]))
      assert length(links(html)) == 3
      assert html =~ "Envía estos enlaces"

      # sent again, what was invited is said to be so, and what was shown stays
      html = submit(view, "pedro@example.com\nnuevo@example.com")
      assert has_element?(view, "#welcome-refused li", "Ya tiene una invitación pendiente")
      assert length(links(html)) == 4
    end

    test "ON23 says nothing about a platform account", %{conn: conn, ana: ana} do
      operator = create_user(["operator"])
      {:ok, view, _} = live(conn, @invite)

      html = submit(view, operator.email)

      assert invitations(ana)[operator.email]
      refute has_element?(view, "#welcome-refused")
      assert length(links(html)) == 1
    end

    test "ON24 two e-mails with the same local part, taken and reserved names get a number",
         %{conn: conn, ana: ana} do
      member("marta")
      {:ok, view, _} = live(conn, @invite)

      submit(view, """
      marta@uno.example
      marta@dos.example
      José.Pérez+x@uno.example
      instance-admin@uno.example
      ana@dos.example
      ___@uno.example
      """)

      ids = Map.new(invitations(ana), fn {email, i} -> {email, i.actor_id} end)

      assert ids == %{
               "marta@uno.example" => "marta-2",
               "marta@dos.example" => "marta-3",
               "José.Pérez+x@uno.example" => "jose-perez-x",
               "instance-admin@uno.example" => "instance-admin-2",
               "ana@dos.example" => "ana-2",
               "___@uno.example" => "member"
             }
    end

    test "ON23 takes the addresses out of what a list is pasted with", %{conn: conn, ana: ana} do
      {:ok, view, _} = live(conn, @invite)

      html =
        submit(view, """
        marta@example.com,
        marta@example.com
        luis@example.com;
        \u200Bz@example.com\uFEFF
        a@example.com, b@example.com;c@example.com d@example.com\te@example.com
        "f@example.com"
        <g@example.com>,
        Marta Gil <h@example.com>
        "Gil, Iker" <i@example.com>;
        o'brien@example.com
        """)

      assert invitations(ana) |> Map.keys() |> Enum.sort() ==
               Enum.sort(~w(a@example.com b@example.com c@example.com d@example.com e@example.com
                    f@example.com g@example.com h@example.com i@example.com luis@example.com
                    marta@example.com o'brien@example.com z@example.com))

      refute has_element?(view, "#welcome-refused")
      assert length(links(html)) == 13
    end

    test "ON23 refuses whole what it cannot tell apart, and punctuation inside an address",
         %{conn: conn, ana: ana} do
      wrong = [
        "Marta Gil marta@example.com",
        "A <a@example.com>, B <b@example.com>",
        "Marta <marta at example>",
        "no es un correo",
        "mailto:c@example.com",
        "d@example.com.",
        "e@exa,mple.com",
        "f(x)@example.com",
        "g..h@example.com"
      ]

      {:ok, view, _} = live(conn, @invite)
      html = submit(view, Enum.join(wrong, "\n"))

      assert invitations(ana) == %{}

      assert text_of(html, "#welcome-emails") == Enum.join(wrong, "\n")
    end

    test "ON23 counts the addresses, not the lines", %{conn: conn, ana: ana} do
      {:ok, view, _} = live(conn, @invite)

      assert submit(view, Enum.map_join(1..21, ", ", &"p#{&1}@example.com")) =~ "Como mucho 20"
      assert invitations(ana) == %{}
    end

    test "ON23 more than 20 are all refused and the text stays", %{conn: conn, ana: ana} do
      {:ok, view, _} = live(conn, @invite)
      text = Enum.map_join(1..21, "\n", &"p#{&1}@example.com")

      html = submit(view, text)

      assert html =~ "Como mucho 20"
      assert text_of(html, "#welcome-emails") == text
      assert invitations(ana) == %{}

      # twenty, with one repeated, are accepted
      text = Enum.map_join(1..20, "\n", &"p#{&1}@example.com") <> "\np1@example.com"
      submit(view, text)
      assert map_size(invitations(ana)) == 20
    end

    test "ON23 a text far too long, and an empty one, invite nobody", %{conn: conn, ana: ana} do
      {:ok, view, _} = live(conn, @invite)

      assert submit(view, String.duplicate("a", 20_000)) =~ "El texto es demasiado largo"
      assert submit(view, "  \n ") =~ "Escribe al menos un correo"
      assert invitations(ana) == %{}
    end

    test "ON25 with mail, the sent ones are listed and no link is shown", %{conn: conn} do
      with_mail()
      {:ok, view, _} = live(conn, @invite)

      html = submit(view, "marta@example.com")

      assert_received {:mail, %{to: "marta@example.com"}}
      assert html =~ "Invitaciones enviadas"
      assert has_element?(view, "#welcome-sent li", "marta@example.com")
      assert has_element?(view, "#welcome-sent li", "Enviado por correo")
      assert links(html) == []
      refute html =~ "no se volverán a mostrar"
      refute has_element?(view, "#language-picker")
    end

    test "ON25 a failed or crashed sending shows its link, and the others are still sent",
         %{conn: conn, ana: ana} do
      with_mail()
      {:ok, view, _} = live(conn, @invite)

      {html, log} =
        ExUnit.CaptureLog.with_log(fn ->
          submit(view, "fail@example.com\ncrash@example.com\nok@example.com")
        end)

      assert_received {:mail, %{to: "ok@example.com"}}
      assert map_size(invitations(ana)) == 3
      assert length(links(html)) == 2
      assert html =~ "No se han podido enviar algunos correos"
      assert html =~ "no se volverán a mostrar"
      assert has_element?(view, "#welcome-sent button[aria-label*='fail@example.com']")
      refute log =~ "inv_"

      {:ok, _, html} = live(conn, @invite)
      assert links(html) == []
    end

    test "ON26 says it is sending, takes nothing else meanwhile and then lets continue",
         %{conn: conn, ana: ana} do
      with_mail(delay: 300)
      {:ok, view, _} = live(conn, @invite)

      html = view |> element("#welcome-invite") |> render_submit(%{"emails" => "a@example.com"})

      assert html =~ "Enviando las invitaciones"
      assert has_element?(view, "#welcome-enter[disabled]")
      refute has_element?(view, "#language-picker")
      render_hook(view, "invite", %{"emails" => "b@example.com"})
      render_hook(view, "finish", %{})
      sent(view)

      assert Map.keys(invitations(ana)) == ["a@example.com"]

      # ON27: sending the invitations does not end it
      assert {:error, {:live_redirect, %{to: @welcome}}} = live(conn, "/n/estudio")

      assert {:error, {:live_redirect, %{to: "/n/estudio"}}} =
               view |> element("#welcome-enter") |> render_click()

      assert {:ok, _, _} = live(conn, "/n/estudio")
    end

    test "ON26 the e-mails leave also when the page is closed, and a failure is logged without them",
         %{conn: conn, ana: ana} do
      with_mail(delay: 200)
      {:ok, view, _} = live(conn, @invite)

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          view
          |> element("#welcome-invite")
          |> render_submit(%{"emails" => "a@example.com\nfail@example.com\nb@example.com"})

          Process.flag(:trap_exit, true)
          GenServer.stop(view.pid, {:shutdown, :closed})

          assert_receive {:mail, %{to: "a@example.com"}}, 5_000
          assert_receive {:mail, %{to: "b@example.com"}}, 5_000

          for pid <- Task.Supervisor.children(TejenteWeb.MailTasks) do
            ref = Process.monitor(pid)
            assert_receive {:DOWN, ^ref, :process, ^pid, _}, 5_000
          end
        end)

      assert log =~ "invitation mail not sent"
      refute log =~ "fail@example.com"
      refute log =~ "inv_"
      assert invitations(ana)["fail@example.com"].state == :pending
    end

    test "ON25 a crash of the page prints no link nor token", %{conn: conn} do
      {:ok, view, _} = live(conn, @invite)
      assert submit(view, "a@example.com") =~ "/invitations/inv_"

      level = Logger.level()
      Logger.configure(level: :debug)
      on_exit(fn -> Logger.configure(level: level) end)
      Process.flag(:trap_exit, true)

      log =
        ExUnit.CaptureLog.capture_log([level: :debug], fn ->
          ref = Process.monitor(view.pid)
          GenServer.cast(view.pid, :boom)
          assert_receive {:DOWN, ^ref, :process, _, _}, 5_000
          Logger.flush()
        end)

      Logger.configure(level: level)

      # the report does print the assigns of the page
      assert log =~ "a@example.com"
      refute log =~ "inv_"
    end

    test "ON23 only an administrator invites: one who stopped being it goes back",
         %{conn: conn} do
      {_, user} = member("eva", true)
      {:ok, view, _} = live(conn, @invite)

      {:ok, _} =
        Tejente.Networks.Memberships.Application.SetNetworkAdmin.run(%{
          actor: Actor.user(user.id, []),
          network: "estudio",
          actor_id: "ana",
          admin: false
        })

      assert {:error, {:live_redirect, %{to: "/n/estudio"}}} =
               view
               |> element("#welcome-invite")
               |> render_submit(%{"emails" => "a@example.com"})

      {:ok, members} =
        ListMembers.run(%{actor: Actor.user(user.id, []), network: "estudio"})

      assert length(members) == 2
      {:ok, list} = ListInvitations.run(%{actor: Actor.user(user.id, []), network: "estudio"})
      assert list == []
    end
  end
end
