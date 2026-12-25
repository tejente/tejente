defmodule TejenteWeb.LegalAcceptanceTest do
  # LT11, LT13-LT18: accepting the legal texts, at creating an account and later from the notice.
  use TejenteWeb.Test.ConnCase, async: false

  import TejenteWeb.Test.LegalHelpers
  import TejenteWeb.Test.OpenRegistrationHelpers, only: [publish: 0, publish: 1]

  alias Tejente.Accounts.Users.Application.CreateTemporaryUser
  alias Tejente.Shared.Actor
  alias TejenteWeb.Test.McpHelpers

  @password "correct horse battery"
  @changed "Las condiciones han cambiado"

  defp email, do: "persona-#{System.unique_integer([:positive])}@estudio.example"

  defp register(conn, mark) do
    user = %{password: @password, password_confirmation: @password, terms: "true"}
    user = if mark, do: Map.put(user, :legal_shown, mark), else: user
    post(conn, ~p"/register", %{user: user})
  end

  # a member of a network of their own, signed in; the account never accepted anything
  defp member(conn) do
    network = McpHelpers.unique("lt")
    McpHelpers.create_network(network)
    {conn, user} = log_in(conn)
    McpHelpers.add_member(network, user, "ana", [], true)
    %{conn: conn, user: user, network: network}
  end

  defp accept(conn, number, params \\ %{}) do
    post(
      conn,
      "/legal/accept",
      Map.merge(
        %{"number" => to_string(number), "locale" => "es", "return_to" => "/settings"},
        params
      )
    )
  end

  defp pages(network), do: ["/n/#{network}", "/networks?todas=1", "/settings"]

  defp notice?(conn, path) do
    {:ok, view, _html} = live(conn, path)
    has_element?(view, "#legal-pending")
  end

  describe "creating an account from an invitation" do
    test "LT11 LT13 the account keeps the number it was shown, the language and the date",
         %{conn: conn} do
      publish()
      email = email()
      {conn, _} = invited(conn, email)
      mark = conn |> get(~p"/register") |> html_response(200) |> shown_in()
      before = DateTime.utc_now()

      assert conn |> register(mark) |> get_session("user_token")
      assert %{number: 1, locale: "es", hash: hash, accepted_at: at} = accepted(email)
      assert hash == TejenteWeb.Legal.shown("es").hash
      assert DateTime.compare(at, before) != :lt
    end

    test "LT11 with the default text in force it keeps no number and the hash of the text",
         %{conn: conn} do
      email = email()
      {conn, _} = invited(conn, email)

      assert conn |> register(shown()) |> get_session("user_token")
      assert %{number: nil, hash: hash} = accepted(email)
      assert hash == TejenteWeb.Legal.shown("es").hash
    end

    test "LT13 published between showing and sending: no account, and the page asks again",
         %{conn: conn} do
      publish()
      email = email()
      {conn, _} = invited(conn, email)
      old = conn |> get(~p"/register") |> html_response(200) |> shown_in()
      publish(%{terms_en: "New terms."})

      refused = register(conn, old)
      html = html_response(refused, 422)
      assert html =~ @changed
      assert accepted(email) == :no_account

      new = shown_in(html)
      assert new != old
      assert conn |> register(new) |> get_session("user_token")
      assert %{number: 2} = accepted(email)
    end

    test "LT13 what the form carries is checked: none, a made up one or another language creates nothing",
         %{conn: conn} do
      publish()
      email = email()
      {conn, _} = invited(conn, email)
      [number, _locale, hash] = String.split(shown(), ":")

      for mark <- [nil, "", "x", "9:es:#{hash}", "#{number}:xx:#{hash}", "#{number}:es:abc"] do
        assert conn |> register(mark) |> html_response(422) =~ @changed
      end

      assert accepted(email) == :no_account
    end
  end

  describe "open registration" do
    import TejenteWeb.Test.OpenRegistrationHelpers

    setup do
      open_registration()
    end

    defp step_two(conn, email) do
      {page, mail} = ask(conn, email)
      [_, id] = Regex.run(~r/name="user\[request_id\]" value="([^"]+)"/, page.resp_body)
      code = mail && List.first(Regex.run(~r/\b\d{6}\b/, mail.text) || [])

      {page,
       %{
         "email" => email,
         "request_id" => id,
         "code" => code || "123456",
         "name" => "Ana Ruiz",
         "password" => password(),
         "terms" => "true",
         "legal_shown" => shown_in(page.resp_body)
       }}
    end

    test "LT11 LT13 the account keeps what it was shown", %{conn: conn} do
      email = email()
      {page, user} = step_two(conn, email)
      number = TejenteWeb.Legal.current().number

      answer = post(recycle(page), "/sign-up", %{"user" => user})
      assert redirected_to(answer) == "/sign-up/network"
      assert %{number: ^number, locale: "es"} = accepted(email)
    end

    test "LT13 published meanwhile: nothing is created and the code still works", %{conn: conn} do
      email = email()
      {page, user} = step_two(conn, email)
      publish(%{terms_en: "New terms."})

      html = post(recycle(page), "/sign-up", %{"user" => user}) |> html_response(422)
      assert html =~ @changed
      assert accepted(email) == :no_account

      again = %{user | "legal_shown" => shown_in(html)}

      assert post(recycle(page), "/sign-up", %{"user" => again}) |> redirected_to() ==
               "/sign-up/network"

      number = TejenteWeb.Legal.current().number
      assert %{number: ^number} = accepted(email)
    end

    test "LT13 OR7 the answer is the same whether or not the e-mail has an account", %{conn: conn} do
      known = create_user()

      [new, taken] =
        for email <- [email(), known.email] do
          {page, user} = step_two(conn, email)
          publish(%{terms_en: "Terms for #{email}."})

          post(recycle(page), "/sign-up", %{"user" => user})
          |> html_response(422)
          |> String.replace(~r/(value|content)="[^"]*"/, "")
          |> String.replace(~r/[\w.-]+@[\w.-]+/, "")
        end

      assert new == taken
    end
  end

  describe "the notice" do
    test "LT14 in a network, the picker and the settings, until it is accepted, and again after a new one",
         %{conn: conn} do
      %{conn: conn, network: network} = member(conn)
      publish()

      for path <- pages(network) do
        {:ok, view, _html} = live(conn, path)
        assert has_element?(view, ~s(#legal-pending a[href="/legal/terms"])), path
        assert has_element?(view, ~s(#legal-pending a[href="/legal/privacy"])), path
        assert has_element?(view, ~s(#legal-accept input[name="number"][value="1"])), path
      end

      # it blocks nothing, and follows LiveView navigation
      {:ok, view, _html} = live(conn, "/n/#{network}")

      {:ok, work, _html} =
        view |> element("#account") |> render_click() |> follow_redirect(conn)

      assert has_element?(work, "#legal-pending")

      assert conn |> accept(1) |> redirected_to() == "/settings"
      for path <- pages(network), do: refute(notice?(conn, path), path)

      publish(%{terms_en: "New terms."})
      for path <- pages(network), do: assert(notice?(conn, path), path)
    end

    test "LT14 the button comes back to the page it was on", %{conn: conn} do
      %{conn: conn, network: network} = member(conn)
      publish()

      {:ok, view, _html} = live(conn, "/n/#{network}/claims?q=a")

      assert has_element?(
               view,
               ~s(#legal-accept input[name="return_to"][value="/n/#{network}/claims?q=a"])
             )

      assert has_element?(view, ~s(#legal-accept[action="/legal/accept"][method="post"]))
    end

    test "LT14 an account with a temporary password sees it once it has its own", %{conn: conn} do
      publish()
      admin = Actor.user("admin", ["accounts.user.create_temporary"])
      email = email()

      {:ok, %{user_id: id, temporary_password: temporary}} =
        CreateTemporaryUser.run(%{actor: admin, id: Ecto.UUID.generate(), email: email})

      network = McpHelpers.unique("lt")
      McpHelpers.create_network(network)
      McpHelpers.add_member(network, %{id: id}, "temporal", [], false)

      conn = post(conn, "/log-in", %{"user" => %{"email" => email, "password" => temporary}})
      assert redirected_to(conn) == "/change-password"

      conn =
        post(recycle(conn), "/change-password", %{
          "user" => %{"password" => @password, "password_confirmation" => @password}
        })

      assert conn |> recycle() |> notice?("/n/#{network}")
      assert accepted(email) == nil
    end

    test "LT15 none for a platform account, a visitor, or with nothing published", %{conn: conn} do
      %{conn: member, network: network} = member(conn)
      for path <- pages(network), do: refute(notice?(member, path), path)

      publish()
      {platform, _} = log_in(build_conn(), ["instance_admin"])
      refute notice?(platform, "/settings")

      for path <- ["/log-in", "/legal/terms", "/legal/privacy"] do
        refute build_conn() |> get(path) |> html_response(200) =~ "legal-pending"
      end

      refute member |> get("/legal/terms") |> html_response(200) =~ "legal-pending"
    end
  end

  describe "accepting" do
    test "LT16 it is only for the account signed in, whatever is sent", %{conn: conn} do
      %{conn: conn, user: user} = member(conn)
      other = create_user()
      publish()

      accept(conn, 1, %{"user_id" => other.id, "user" => %{"id" => other.id}})

      assert %{number: 1, locale: "es", hash: hash} = accepted(user.email)
      assert hash == TejenteWeb.Legal.shown("es").hash
      assert accepted(other.email) == nil
    end

    test "LT11 LT16 accepting twice keeps the first date", %{conn: conn} do
      %{conn: conn, user: user} = member(conn)
      publish()
      accept(conn, 1)
      first = accepted(user.email)

      assert conn |> accept(1, %{"locale" => "en"}) |> redirected_to() == "/settings"
      assert accepted(user.email) == first
    end

    test "LT16 it keeps the language the notice was shown in, not the one of the request",
         %{conn: conn} do
      %{conn: conn, user: user} = member(conn)
      publish(%{terms_es: "Condiciones."})

      accept(conn, 1, %{"locale" => "en"})

      assert %{locale: "en", hash: hash} = accepted(user.email)
      assert hash == TejenteWeb.Legal.shown("en").hash
    end

    test "LT16 one that is no longer in force is refused and the notice is shown again",
         %{conn: conn} do
      %{conn: conn, user: user} = member(conn)
      publish()
      publish(%{terms_en: "New terms."})

      refused = accept(conn, 1)
      assert redirected_to(refused) == "/settings"
      assert Phoenix.Flash.get(refused.assigns.flash, :error) =~ @changed
      assert accepted(user.email) == nil

      for params <- [
            %{"number" => "x"},
            %{"number" => ["2"]},
            %{"locale" => "xx"},
            %{"locale" => %{}}
          ] do
        accept(conn, 2, params)
      end

      assert accepted(user.email) == nil
    end

    test "LT16 the address to come back to is a path of this application, or /networks",
         %{conn: conn} do
      %{conn: conn} = member(conn)
      publish()

      for address <- [
            "//evil.example",
            "/\\evil.example",
            "/%09/evil.example",
            "/a/%09",
            "https://evil.example/x",
            "javascript:alert(1)",
            "/a\r\nb",
            "/a\tb",
            "",
            ["/settings"]
          ] do
        assert conn |> accept(1, %{"return_to" => address}) |> redirected_to() == "/networks",
               inspect(address)
      end

      assert conn |> accept(1, %{"return_to" => "/n/a?x=1"}) |> redirected_to() == "/n/a?x=1"
    end

    test "LT16 a visitor or an agent cannot, and the request needs its token", %{conn: conn} do
      publish()
      assert conn |> accept(1) |> redirected_to() == "/log-in"

      agent = with_api_key(build_conn(), ["knowledge.claim.read"])
      assert agent |> accept(1) |> redirected_to() == "/log-in"

      %{conn: conn, user: user} = member(build_conn())

      assert_raise Plug.CSRFProtection.InvalidCSRFTokenError, fn ->
        conn |> put_private(:plug_skip_csrf_protection, false) |> accept(1)
      end

      assert accepted(user.email) == nil
    end
  end

  describe "the settings of the account" do
    test "LT17 say which version was accepted and when", %{conn: conn} do
      %{conn: conn} = member(conn)
      {:ok, view, _html} = live(conn, "/settings")
      refute has_element?(view, "#legal-accepted")

      publish()
      accept(conn, 1)
      {:ok, view, _html} = live(conn, "/settings")
      text = view |> element("#legal-accepted") |> render()
      assert text =~ "publicación 1"
      assert text =~ TejenteWeb.Format.date(DateTime.utc_now(), "es")
    end

    test "LT17 also the default text, accepted when the account was created", %{conn: conn} do
      email = email()
      {conn, _} = invited(conn, email)
      conn = register(conn, shown())

      {:ok, view, _html} = conn |> recycle() |> live("/settings")
      assert view |> element("#legal-accepted") |> render() =~ "texto por defecto"
    end
  end

  describe "the totals of the instance" do
    test "LT18 how many have accepted and how many have not, with nobody named", %{conn: conn} do
      %{conn: member, user: user} = member(conn)
      other = create_user()
      {platform, admin} = log_in(build_conn(), ["instance_admin"])

      {:ok, view, _html} = live(platform, "/admin/settings/legal")
      refute has_element?(view, "#legal-totals")

      publish()
      accept(member, 1)

      %{rows: [[accounts]]} =
        Tejente.Accounts.Shared.Infrastructure.Repo.query!(
          "SELECT count(*) FROM accounts.users WHERE roles = '{}'"
        )

      {:ok, view, _html} = live(platform, "/admin/settings/legal")
      assert has_element?(view, "#legal-accepted-count", "1")
      assert has_element?(view, "#legal-pending-count", Integer.to_string(accounts - 1))

      totals = view |> element("#legal-totals") |> render()

      for email <- [user.email, other.email, admin.email],
          do: refute(totals =~ email)

      refute render(view) =~ user.email
      refute render(view) =~ other.email
    end
  end

  test "LT1 the default texts say that what was accepted is kept" do
    sentence =
      "The version you accepted and its date are kept with your account, and you are told on this server when it changes."

    for document <- [:terms, :privacy] do
      assert TejenteWeb.Legal.default_text(document)
             |> String.trim()
             |> String.ends_with?(sentence)
    end
  end
end
