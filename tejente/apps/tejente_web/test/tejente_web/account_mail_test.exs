defmodule TejenteWeb.AccountMailTest do
  # ML8-ML10: what lets a person into their account goes by the mail of their network only when they belong to
  # no other.
  use TejenteWeb.Test.ConnCase, async: false

  import ExUnit.CaptureLog
  import TejenteWeb.Test.NetworkMailHelpers

  alias Tejente.Accounts.Users.Domain.{Role, User}
  alias Tejente.Networks.Networks.Application.SuspendNetwork
  alias Tejente.Shared.Actor
  alias TejenteWeb.Mail.AccountMail
  alias TejenteWeb.Test.{McpHelpers, OAuthFlow}

  @new "my own long passphrase"

  setup do
    McpHelpers.create_network("estudio", [])
    McpHelpers.create_network("taller", [])

    ana = create_user()
    McpHelpers.add_member("estudio", ana, "ana", [], true)
    eva = create_user()
    McpHelpers.add_member("taller", eva, "eva", [], true)

    OAuthFlow.pilot(["estudio", "taller"])
    restore_mail()
    network_answers()
    instance_mail()
    own_mail("estudio", ana)
    no_instance_mail()

    %{ana: ana, eva: eva}
  end

  # ── people ──

  defp person(:one), do: joined(["estudio"])
  defp person(:two), do: joined(["estudio", "taller"])
  defp person(:none), do: create_user()

  # a platform account takes no membership (AUTH21): the role is written past the use case that refuses it
  defp person(:platform) do
    user = joined(["estudio"])
    deps = Tejente.Shared.Deps.fetch(:tejente_accounts, Tejente.Accounts.Users)

    {:ok, id} = Tejente.Accounts.Shared.Domain.UserId.new(user.id)
    {:ok, role} = Role.new("instance_admin")
    {changed, _events} = deps.repository.search(id) |> User.grant_role(role)
    :ok = deps.repository.save_roles(changed)
    user
  end

  defp joined(networks) do
    user = create_user()

    Enum.each(
      networks,
      &McpHelpers.add_member(&1, user, "p#{System.unique_integer([:positive])}")
    )

    user
  end

  # ── the four messages ──

  # the sending leaves the request: wait for it, never more than 5 seconds
  defp settle(tries \\ 500) do
    cond do
      Task.Supervisor.children(TejenteWeb.MailTasks) == [] -> :ok
      tries == 0 -> flunk("mail tasks did not end")
      true -> Process.sleep(10) && settle(tries - 1)
    end
  end

  defp sent do
    settle()
    collect([])
  end

  defp collect(acc) do
    receive do
      {way, body} when way in [:network_mail, :instance_mail] -> collect([{way, body} | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  defp recover(email), do: post(build_conn(), ~p"/password/recover", %{user: %{email: email}})
  defp ask_code(email), do: post(build_conn(), ~p"/log-in/code", %{user: %{email: email}})

  defp ask_pin(email, network \\ "estudio") do
    params =
      OAuthFlow.authorize_params(OAuthFlow.register(), network, OAuthFlow.verifier())

    params |> OAuthFlow.open() |> OAuthFlow.submit("/oauth/authorize/email", %{"email" => email})
  end

  defp change_password(user) do
    {conn, _token} = signed_in(user)
    {:ok, view, _} = live(conn, "/settings")

    view
    |> form("#password-form",
      pw: %{current: user.password, new: @new, repeat: @new, close_others: "false"}
    )
    |> render_submit()
  end

  defp signed_in(user) do
    {:ok, token} =
      Tejente.Accounts.Users.Application.LogIn.run(%{email: user.email, password: user.password})

    {Plug.Test.init_test_session(build_conn(), %{user_token: token}), token}
  end

  defp all_four(user) do
    for send <- [&recover(&1.email), &ask_code(&1.email), &ask_pin(&1.email), &change_password/1] do
      send.(user)
      for {way, _} <- sent(), do: way
    end
  end

  defp suspend(network) do
    {:ok, _} =
      SuspendNetwork.run(%{actor: Actor.user("root", ~w(networks.network.suspend)), id: network})
  end

  # a send under way: its task, once it has started
  defp slow_send(email, takes) do
    test = self()

    AccountMail.deliver_later(fn ->
      send(test, :sending)
      Process.sleep(takes)
      message(email)
    end)

    assert_receive :sending, 2_000
    [task] = Task.Supervisor.children(TejenteWeb.MailTasks)
    task
  end

  defp put_env(key, value) do
    previous = Application.fetch_env(:tejente_web, key)
    Application.put_env(:tejente_web, key, value)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:tejente_web, key, value)
        :error -> Application.delete_env(:tejente_web, key)
      end
    end)
  end

  # ── tests ──

  test "ML8 a person of one network recovers the password through its mail", %{ana: ana} do
    assert build_conn() |> get(~p"/log-in") |> html_response(200) =~ ~s(href="/password/recover")
    assert recover(ana.email).status == 200

    assert [{:network_mail, %{"to" => [to], "from" => "estudio@own.es", "text" => text}}] = sent()
    assert to == ana.email

    [_, token] = Regex.run(~r{/password/reset\?token=([A-Za-z0-9_-]+)}, text)

    conn =
      post(build_conn(), ~p"/password/reset", %{
        token: token,
        user: %{password: @new, password_confirmation: @new}
      })

    assert redirected_to(conn)
    assert get_session(conn, :user_token)
  end

  test "ML8 a person of one network signs in with a code of its mail", %{ana: ana} do
    conn = ask_code(ana.email)
    [_, id] = Regex.run(~r/name="request_id" value="([0-9a-f-]{36})"/, html_response(conn, 200))

    assert [{:network_mail, %{"text" => text}}] = sent()
    [_, code] = Regex.run(~r/\b(\d{6})\b/, text)

    conn =
      post(build_conn(), ~p"/log-in/code/verify", %{
        request_id: id,
        user: %{email: ana.email, code: code}
      })

    assert get_session(conn, :user_token)
  end

  test "ML8 a person of one network gets the PIN of its mail", %{ana: ana} do
    conn = ask_pin(ana.email)
    assert [{:network_mail, %{"text" => text}}] = sent()
    [_, pin] = Regex.run(~r/Tu PIN: (\d{6})/, text)

    conn = OAuthFlow.submit(conn, "/oauth/authorize/pin", %{"pin" => pin})
    assert html_response(conn, 200) =~ "Permitir"
  end

  test "ML8 a person of one network gets the password notice by its mail", %{ana: ana} do
    assert change_password(ana) =~ "aviso al correo"
    assert [{:network_mail, %{"to" => [to]}}] = sent()
    assert to == ana.email
  end

  test "ML8 a suspended network still counts as one more", %{ana: ana} do
    two = person(:two)
    suspend("taller")

    recover(two.email)
    assert sent() == []

    instance_mail()
    AccountMail.deliver(message(two.email))
    assert [{:instance_mail, _}] = sent()
    assert ana
  end

  test "ML8 the mail of a suspended network carries no message of an account", %{ana: ana} do
    suspend("estudio")

    AccountMail.deliver(message(ana.email))
    assert sent() == []

    instance_mail()
    AccountMail.deliver(message(ana.email))
    assert [{:instance_mail, _}] = sent()
  end

  test "ML8 ML10 the PIN door of a suspended network does not count its mail" do
    suspend("estudio")

    conn =
      OAuthFlow.register()
      |> OAuthFlow.authorize_params("estudio", OAuthFlow.verifier())
      |> OAuthFlow.open()

    assert conn.status == 503
  end

  test "ML9 a send under way when the server stops is finished", %{ana: ana} do
    task = slow_send(ana.email, 300)
    :ok = Task.Supervisor.terminate_child(TejenteWeb.MailTasks, task)
    assert [{:network_mail, _}] = sent()
  end

  test "ML8 ML9 a send cut short by the server stopping is logged, with nothing of it", %{
    ana: ana
  } do
    put_env(AccountMail, shutdown: 50)
    task = slow_send(ana.email, 5_000)

    log =
      capture_log(fn ->
        :ok = Task.Supervisor.terminate_child(TejenteWeb.MailTasks, task)
      end)

    assert log =~ "account mail not sent: cut short by the server stopping"
    refute log =~ ana.email
    assert sent() == []
  end

  for who <- [:two, :platform, :none] do
    test "ML8 #{who}: never through the mail of a network, with no mail of the instance" do
      user = person(unquote(who))
      assert all_four(user) == [[], [], [], []]
    end

    test "ML8 #{who}: never through the mail of a network, when that of the instance fails" do
      instance_mail(500)
      user = person(unquote(who))

      # recovery, code, PIN and notice: each tried by the instance and by nothing else; an account without
      # networks gets no PIN at all (OA3)
      pin = if unquote(who) == :none, do: [], else: [:instance_mail]
      assert all_four(user) == [[:instance_mail], [:instance_mail], pin, [:instance_mail]]
    end
  end

  test "ML8 two networks: the four messages go by the mail of the instance" do
    instance_mail()
    user = person(:two)

    for send <- [&recover(&1.email), &ask_code(&1.email), &ask_pin(&1.email), &change_password/1] do
      send.(user)
      assert [{:instance_mail, _}] = sent()
    end
  end

  test "ML8 a second network joined between asking and sending: only the instance", %{ana: ana} do
    instance_mail()
    test = self()
    message = message(ana.email)

    AccountMail.deliver_later(fn ->
      send(test, {:asked, self()})

      receive do
        :send -> message
      end
    end)

    assert_receive {:asked, task}, 2000
    McpHelpers.add_member("taller", ana, "ana")
    send(task, :send)

    assert [{:instance_mail, _}] = sent()
  end

  test "ML8 when the mail of the network fails, the one of the instance is used", %{ana: ana} do
    instance_mail()
    network_answers(500)

    recover(ana.email)

    assert [{:network_mail, _}, {:instance_mail, %{"to" => [to]}}] = sent()
    assert to == ana.email
  end

  test "ML9 the same page for no account, one network, two and no mail for them", ctx do
    emails = [
      "nobody@example.com",
      ctx.ana.email,
      person(:two).email,
      ctx.eva.email
    ]

    for {ask, asked} <- [{&recover/1, "recover"}, {&ask_code/1, "code"}] do
      pages = for email <- emails, do: page(ask.(email), email)
      assert [one] = Enum.uniq(pages), asked
      assert one =~ "pregunta a quien administra tu red"
      sent()
    end
  end

  test "ML9 the request waits neither for the choice of the mail nor for the sending", %{ana: ana} do
    test = self()

    Application.put_env(:tejente_web, TejenteWeb.Mail.NetworkMail,
      post: fn _url, _headers, _body ->
        Process.sleep(1_000)
        send(test, :delivered)
        {:ok, 200, "{}"}
      end
    )

    # the choice asks for the memberships of the person: make that slow too
    slow = {__MODULE__, System.unique_integer()}

    :ok =
      :telemetry.attach(
        slow,
        Tejente.Networks.Shared.Infrastructure.Repo.config()[:telemetry_prefix] ++ [:query],
        fn _, _, %{source: source}, _ ->
          if source == "memberships", do: Process.sleep(1_000)
        end,
        nil
      )

    on_exit(fn -> :telemetry.detach(slow) end)

    for ask <- [&recover/1, &ask_code/1, &ask_pin/1] do
      started = System.monotonic_time(:millisecond)
      assert ask.(ana.email).status == 200
      took = System.monotonic_time(:millisecond) - started
      assert_receive :delivered, 5_000
      settle()

      # the PIN page asks the membership once itself, to make the PIN (OA3)
      assert took < if(ask == (&ask_pin/1), do: 2_000, else: 900)
    end
  end

  test "ML9 recovery and code exist while some active network has mail, and only then" do
    for path <- [~p"/password/recover", ~p"/log-in/code"] do
      assert build_conn() |> get(path) |> html_response(200)
    end

    {:ok, _} =
      SuspendNetwork.run(%{
        actor: Actor.user("root", ~w(networks.network.suspend)),
        id: "estudio"
      })

    for path <- [~p"/password/recover", ~p"/log-in/code"] do
      assert build_conn() |> get(path) |> html_response(404)
    end

    html = build_conn() |> get(~p"/log-in") |> html_response(200)
    refute html =~ "/password/recover"
    refute html =~ "/log-in/code"
  end

  test "ML10 the PIN door asks whether the network of the request has mail" do
    open = fn network ->
      OAuthFlow.register()
      |> OAuthFlow.authorize_params(network, OAuthFlow.verifier())
      |> OAuthFlow.open()
    end

    assert open.("estudio").status == 200
    assert open.("taller").status == 503
  end

  test "ML10 a person of several networks without mail of the instance sees the same PIN page" do
    conn = ask_pin(person(:two).email)
    assert html_response(conn, 200) =~ "Escribe tu PIN"
    assert sent() == []
  end

  test "ML8 no log holds an address, a link, a code or a PIN", %{ana: ana} do
    two = person(:two)

    # config/test.exs keeps only warnings: the level of production, so its info lines are really checked
    # (at debug, Phoenix and Ecto dump the parameters of every request and query)
    previous = Logger.level()
    Logger.configure(level: :info)
    on_exit(fn -> Logger.configure(level: previous) end)

    log =
      capture_log([level: :info], fn ->
        # by the network, failing with no other way, then with one, and with no mail for the person
        network_answers(500)

        by_network =
          Enum.flat_map([&recover/1, &ask_code/1, &ask_pin/1], &(&1.(ana.email) && sent()))

        instance_mail(500)
        recover(ana.email)
        by_both = sent()
        no_instance_mail()
        recover(two.email)
        ask_code(two.email)
        ask_pin(two.email)
        send(self(), {:messages, by_network ++ by_both ++ sent()})
      end)

    assert_received {:messages, messages}

    assert log =~ "account mail not sent"
    assert log =~ "no mail for this account"
    # the capture does hold the lines of the lower level
    assert log =~ "[info] POST /password/recover"
    refute log =~ ana.email
    refute log =~ two.email
    refute log =~ "password/reset?token="

    secrets =
      for {_way, %{"text" => text}} <- messages,
          [secret] <- Regex.scan(~r/(?<=token=)[A-Za-z0-9_-]+|(?<=: )\d{6}\b|^\d{6}$/m, text),
          uniq: true,
          do: secret

    # the link's token, the code and the PIN
    assert length(secrets) >= 3
    for secret <- secrets, do: refute(log =~ secret)
  end

  test "ML10 the E-mail page of the network says who will not recover and what OAuth needs",
       ctx do
    {conn, _} = signed_in(ctx.ana)
    {:ok, _view, html} = live(conn, "/n/estudio/settings/email")
    assert html =~ "no podrán recuperar la contraseña por correo"
    refute html =~ "TEJENTE_OAUTH_NETWORKS"

    instance_mail()
    OAuthFlow.pilot([])
    instance_mail()
    {:ok, _view, html} = live(conn, "/n/estudio/settings/email")
    refute html =~ "no podrán recuperar la contraseña por correo"
    assert html =~ "TEJENTE_OAUTH_NETWORKS"
  end

  defp message(to), do: %{to: to, subject: "s", text: "t", html: "<p>t</p>"}

  # the pages are the same but for the tokens of the form, the id of the request and the address typed
  defp page(conn, email),
    do:
      conn
      |> html_response(200)
      |> String.replace(~r/content="[\w-]{40,}"/, "content=\"csrf\"")
      |> String.replace(
        ~r/name="_csrf_token" value="[^"]*"/,
        "name=\"_csrf_token\" value=\"csrf\""
      )
      |> String.replace(~r/name="request_id" value="[^"]*"/, "name=\"request_id\" value=\"id\"")
      |> String.replace(email, "email")
end
